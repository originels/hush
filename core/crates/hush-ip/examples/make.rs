//! Makes the file of hush-ip from the two lists of DB-IP.com, unpacked:
//!
//!     cargo run --release -p hush-ip --example make -- <city.mmdb> <asn.mmdb> <year> <month> <file>
//!
//! Then asks it about addresses, and compares it with the lists: add « check » at the end.

use std::collections::HashMap;

use hush_ip::{kind, shown, Book, Kind, Maker, Network, Place};

/// A list in the format of MaxMind: a tree of the bits of the addresses, then what is known of them.
struct List {
    b: Vec<u8>,
    nodes: usize,
    size: usize,
    data: usize,
}

#[derive(Clone, Debug)]
enum Value {
    Text(String),
    Number(f64),
    Map(Vec<(String, Value)>),
    List(Vec<Value>),
}

impl Value {
    fn get(&self, k: &str) -> Option<&Value> {
        match self {
            Value::Map(m) => m.iter().find(|(n, _)| n == k).map(|(_, v)| v),
            Value::List(l) => l.first()?.get(k),
            _ => None,
        }
    }
    fn at(&self, path: &[&str]) -> Option<&Value> {
        path.iter().try_fold(self, |v, k| v.get(k))
    }
    fn text(&self, path: &[&str]) -> String {
        match self.at(path) {
            Some(Value::Text(t)) => t.trim().into(),
            _ => String::new(),
        }
    }
    fn number(&self, path: &[&str]) -> f64 {
        match self.at(path) {
            Some(Value::Number(n)) => *n,
            _ => 0.,
        }
    }
}

impl List {
    fn open(path: &str) -> List {
        let b = std::fs::read(path).expect("list");
        let mark = b"\xab\xcd\xefMaxMind.com";
        let meta = b.windows(mark.len()).rposition(|w| w == mark).expect("not a list") + mark.len();
        let mut l = List { b, nodes: 0, size: 0, data: meta };
        let m = l.value(meta).0;
        l.nodes = m.number(&["node_count"]) as usize;
        l.size = m.number(&["record_size"]) as usize;
        l.data = l.nodes * l.size / 4 + 16;
        l
    }

    fn uint(&self, at: usize, n: usize) -> usize {
        self.b[at..at + n].iter().fold(0, |a, b| a << 8 | *b as usize)
    }

    fn value(&self, mut o: usize) -> (Value, usize) {
        let c = self.b[o] as usize;
        o += 1;
        let mut t = c >> 5;
        if t == 1 {
            let (n, add) = [(1, 0), (2, 2048), (3, 526_336), (4, 0)][c >> 3 & 3];
            let high = if n == 4 { 0 } else { (c & 7) << (8 * n) };
            return (self.value(self.data + (high | self.uint(o, n)) + add).0, o + n);
        }
        if t == 0 {
            t = 7 + self.b[o] as usize;
            o += 1;
        }
        let mut n = c & 31;
        if n > 28 {
            let k = n - 28;
            n = [29, 285, 65_821][k - 1] + self.uint(o, k);
            o += k;
        }
        match t {
            7 => {
                let mut m = vec![];
                for _ in 0..n {
                    let (k, a) = self.value(o);
                    let (v, a) = self.value(a);
                    o = a;
                    if let Value::Text(k) = k {
                        m.push((k, v));
                    }
                }
                (Value::Map(m), o)
            }
            11 => {
                let mut l = vec![];
                for _ in 0..n {
                    let (v, a) = self.value(o);
                    o = a;
                    l.push(v);
                }
                (Value::List(l), o)
            }
            14 => (Value::Number(n as f64), o),
            2 => (Value::Text(String::from_utf8_lossy(&self.b[o..o + n]).into()), o + n),
            3 => (Value::Number(f64::from_be_bytes(self.b[o..o + 8].try_into().unwrap())), o + n),
            15 => (Value::Number(f32::from_be_bytes(self.b[o..o + 4].try_into().unwrap()).into()), o + n),
            _ => (Value::Number(self.b[o..o + n].iter().fold(0., |a, b| a * 256. + f64::from(*b))), o + n),
        }
    }

    fn child(&self, node: usize, side: usize) -> usize {
        let at = node * self.size / 4;
        match (self.size, side) {
            (24, s) => self.uint(at + 3 * s, 3),
            (28, 0) => (self.b[at + 3] as usize >> 4) << 24 | self.uint(at, 3),
            (28, _) => (self.b[at + 3] as usize & 15) << 24 | self.uint(at + 4, 3),
            (_, s) => self.uint(at + 4 * s, 4),
        }
    }

    /// Every range under a node, in order: its first address, and where what is known of it is (0: nothing).
    fn walk(&self, node: usize, bits: u32, of: &mut dyn FnMut(u64, usize)) {
        let mut left = vec![(node, 0u64, bits)];
        while let Some((n, at, bits)) = left.pop() {
            if n >= self.nodes {
                of(at, n.saturating_sub(self.nodes));
            } else if bits == 0 {
                // finer than an IPv6 network: the first of them speaks for all
                let mut n = n;
                while n < self.nodes {
                    n = self.child(n, 0);
                }
                of(at, n - self.nodes);
            } else {
                left.push((self.child(n, 1), at | 1 << (bits - 1), bits - 1));
                left.push((self.child(n, 0), at, bits - 1));
            }
        }
    }

    /// The node of the IPv4: after 96 zeros.
    fn four(&self) -> usize {
        (0..96).fold(0, |n, _| if n < self.nodes { self.child(n, 0) } else { n })
    }

    /// What is known, numbered from 1 with the most frequent first, and the ranges with those numbers.
    fn read<T: Clone + PartialEq>(&self, key: impl Fn(&T) -> String, make: impl Fn(&Value) -> Option<T>) -> ([Vec<(u64, u32)>; 2], Vec<T>) {
        let (mut known, mut seen): (HashMap<usize, usize>, HashMap<String, usize>) = Default::default();
        let mut all: Vec<(T, usize)> = vec![];
        let mut out: [Vec<(u64, u32)>; 2] = Default::default();
        for (six, (node, bits)) in [(self.four(), 32), (0, 64)].into_iter().enumerate() {
            let list = &mut out[six];
            self.walk(node, bits, &mut |at, o| {
                // an address that is nowhere, or the IPv4 again under other names
                let nowhere = o == 0 || six == 1 && (at >> 61 != 1 || at >> 48 == 0x2002);
                let n = if nowhere {
                    0
                } else {
                    *known.entry(o).or_insert_with(|| match make(&self.value(self.data + o - 16).0) {
                        None => 0,
                        Some(v) => *seen.entry(key(&v)).or_insert_with(|| {
                            all.push((v, 0));
                            all.len()
                        }),
                    })
                };
                if list.last().is_none_or(|l| l.1 as usize != n) {
                    list.push((at, n as u32));
                    if n > 0 {
                        all[n - 1].1 += 1;
                    }
                }
            });
        }
        let mut order: Vec<usize> = (0..all.len()).collect();
        order.sort_by_key(|i| std::cmp::Reverse(all[*i].1));
        let mut new = vec![0u32; all.len() + 1];
        for (i, o) in order.iter().enumerate() {
            new[o + 1] = i as u32 + 1;
        }
        for r in out.iter_mut().flatten() {
            r.1 = new[r.1 as usize];
        }
        (out, order.into_iter().map(|i| all[i].0.clone()).collect())
    }
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let [city, asn, year, month, file, rest @ ..] = &a[..] else { panic!("make <city.mmdb> <asn.mmdb> <year> <month> <file> [check]") };
    let as_place = |v: &Value| {
        let country = v.text(&["country", "iso_code"]);
        (country.len() == 2).then(|| Place {
            country,
            region: v.text(&["subdivisions", "names", "en"]),
            city: v.text(&["city", "names", "en"]),
            lat: v.number(&["location", "latitude"]),
            lon: v.number(&["location", "longitude"]),
        })
    };
    let as_network = |v: &Value| {
        let asn = v.number(&["autonomous_system_number"]) as u32;
        (asn > 0).then(|| Network { asn, name: v.text(&["autonomous_system_organization"]) })
    };
    let (cities, networks) = (List::open(city), List::open(asn));
    let ([c4, c6], places) = cities.read(
        // several cities of a country can have the same name: about 10 km tell them apart
        |p: &Place| format!("{}|{}|{}|{:.1}|{:.1}", p.country, p.region, p.city, p.lat, p.lon),
        as_place,
    );
    let ([n4, n6], nets) = networks.read(|n: &Network| format!("{}|{}", n.asn, n.name), as_network);
    println!("ranges {} {} {} {}, places {}, networks {}", c4.len(), c6.len(), n4.len(), n6.len(), places.len(), nets.len());
    let m = Maker { year: year.parse().unwrap(), month: month.parse().unwrap(), ranges: [c4, c6, n4, n6], places, networks: nets };
    let b = m.pack();
    std::fs::write(file, &b).unwrap();
    println!("{} bytes", b.len());
    if rest.is_empty() {
        return;
    }
    // some of the ranges of the lists, asked of the file
    let mut book = Book::open(file.as_ref()).unwrap();
    let start = std::time::Instant::now();
    let (mut asked, mut far) = (0, 0f64);
    for (six, node, bits) in [(false, cities.four(), 32), (true, 0, 64)] {
        let mut i = 0u64;
        cities.walk(node, bits, &mut |at, o| {
            i += 1;
            let ip = shown(six, at);
            if !i.is_multiple_of(997) || kind(ip) != Kind::Public || six && at >> 48 == 0x2002 {
                return;
            }
            let want = (o > 0).then(|| as_place(&cities.value(cities.data + o - 16).0)).flatten();
            let got = book.look(ip).unwrap().place;
            let named = |p: &Option<Place>| p.as_ref().map(|p| (p.country.clone(), p.region.clone(), p.city.clone()));
            assert_eq!(named(&got), named(&want), "{ip}");
            if let (Some(a), Some(b)) = (got, want) {
                far = far.max(((a.lat - b.lat).powi(2) + ((a.lon - b.lon) * b.lat.to_radians().cos()).powi(2)).sqrt() * 111.);
            }
            asked += 1;
        });
    }
    println!("{asked} asked, all the same; {:.2} ms each; farthest {far:.0} km", start.elapsed().as_secs_f64() * 1000. / f64::from(asked));
}
