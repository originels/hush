//! Reads the map the streets are cut from: a PMTiles file (version 3) on a server, by parts, and its vector tiles.

use std::collections::HashMap;
use std::io::Read;

pub type R<T> = Result<T, Box<dyn std::error::Error>>;

pub fn varint(b: &mut &[u8]) -> R<u64> {
    let (mut n, mut by) = (0u64, 0);
    loop {
        let (&c, rest) = b.split_first().ok_or("cut short")?;
        *b = rest;
        n |= u64::from(c & 127).checked_shl(by).ok_or("too long")?;
        by += 7;
        if c < 128 {
            return Ok(n);
        }
    }
}

/// What gzip packed. Its header may have a name and a comment, which are passed over.
fn unzipped(b: &[u8]) -> R<Vec<u8>> {
    if b.len() < 18 || b[..3] != [0x1f, 0x8b, 8] {
        return Err("not gzip".into());
    }
    let mut at = 10;
    if b[3] & 4 != 0 {
        at += 2 + usize::from(u16::from_le_bytes([b[10], b[11]]));
    }
    for flag in [8, 16] {
        if b[3] & flag != 0 {
            at += b[at..].iter().position(|&c| c == 0).ok_or("cut short")? + 1;
        }
    }
    if b[3] & 2 != 0 {
        at += 2;
    }
    miniz_oxide::inflate::decompress_to_vec(b.get(at..).ok_or("cut short")?).map_err(|e| format!("gzip: {e}").into())
}

struct Entry {
    id: u64,
    run: u64,
    length: u64,
    at: u64,
}

fn directory(b: &[u8]) -> R<Vec<Entry>> {
    let raw = unzipped(b)?;
    let b = &mut &raw[..];
    let n = varint(b)? as usize;
    let mut all: Vec<Entry> = Vec::with_capacity(n);
    let mut id = 0;
    for _ in 0..n {
        id += varint(b)?;
        all.push(Entry { id, run: 0, length: 0, at: 0 });
    }
    for e in &mut all {
        e.run = varint(b)?;
    }
    for e in &mut all {
        e.length = varint(b)?;
    }
    for k in 0..n {
        let at = varint(b)?;
        all[k].at = if at == 0 && k > 0 { all[k - 1].at + all[k - 1].length } else { at - 1 };
    }
    Ok(all)
}

/// The number of a tile, along Hilbert's curve.
pub fn number(z: u32, mut x: u64, mut y: u64) -> u64 {
    let (mut d, mut s) = (0, (1u64 << z) >> 1);
    while s > 0 {
        let (rx, ry) = (u64::from(x & s > 0), u64::from(y & s > 0));
        d += s * s * ((3 * rx) ^ ry);
        if ry == 0 {
            if rx == 1 {
                x = s.wrapping_sub(1).wrapping_sub(x) & (s - 1);
                y = s.wrapping_sub(1).wrapping_sub(y) & (s - 1);
            }
            (x, y) = (y, x);
        }
        s >>= 1;
    }
    ((1u64 << (2 * z)) - 1) / 3 + d
}

pub struct Source {
    url: String,
    web: ureq::Agent,
    root: Vec<Entry>,
    leaves: u64,
    tiles: u64,
    read: HashMap<u64, Vec<Entry>>,
}

impl Source {
    pub fn open(url: &str) -> R<Source> {
        let web = ureq::Agent::config_builder().user_agent("map-cut").build().into();
        let mut s = Source { url: url.into(), web, root: vec![], leaves: 0, tiles: 0, read: HashMap::new() };
        let h = s.part(0, 127)?;
        if &h[..8] != b"PMTiles\x03" || h[97] != 2 || h[98] != 2 {
            return Err("not a map of this kind".into());
        }
        let n = |k: usize| u64::from_le_bytes(h[k..k + 8].try_into().unwrap());
        (s.leaves, s.tiles) = (n(40), n(56));
        s.root = directory(&s.part(n(8), n(16))?)?;
        Ok(s)
    }

    fn part(&self, at: u64, length: u64) -> R<Vec<u8>> {
        let mut wrong = None;
        for again in 0..6 {
            std::thread::sleep(std::time::Duration::from_secs(again * again * 3));
            let mut b = Vec::with_capacity(length as usize);
            match self.web.get(&self.url).header("Range", format!("bytes={at}-{}", at + length - 1)).call() {
                Ok(mut r) if r.status() == 206 => match r.body_mut().as_reader().take(length).read_to_end(&mut b) {
                    Ok(n) if n as u64 == length => return Ok(b),
                    _ => wrong = Some("cut short".to_string()),
                },
                Ok(r) => wrong = Some(r.status().to_string()),
                Err(e) => wrong = Some(e.to_string()),
            }
        }
        Err(wrong.unwrap_or_default().into())
    }

    /// Every tile of zoom `z` under the tile `x`, `y` of zoom `of`, unpacked: they follow each other on the curve.
    pub fn under(&mut self, of: u32, x: u64, y: u64, z: u32) -> R<HashMap<(u64, u64), std::rc::Rc<Vec<u8>>>> {
        let many = 1u64 << (2 * (z - of));
        let base = |z: u32| ((1u64 << (2 * z)) - 1) / 3;
        let first = base(z) + (number(of, x, y) - base(of)) * many;
        if self.read.len() > 200 {
            self.read.clear();
        }
        let mut found = vec![];
        for k in 0..self.root.len() {
            let (e, next) = (&self.root[k], self.root.get(k + 1).map_or(u64::MAX, |e| e.id));
            if e.run > 0 {
                found.push((e.id, e.run, e.at, e.length));
            } else if e.id < first + many && next > first {
                let (at, length) = (e.at, e.length);
                if !self.read.contains_key(&at) {
                    let d = directory(&self.part(self.leaves + at, length)?)?;
                    self.read.insert(at, d);
                }
                found.extend(self.read[&at].iter().map(|e| (e.id, e.run, e.at, e.length)));
            }
        }
        found.retain(|e| e.0 < first + many && e.0 + e.1 > first);
        // those that are near each other in the file come together
        let mut parts: Vec<(u64, u64)> = found.iter().map(|e| (e.2, e.2 + e.3)).collect();
        parts.sort_unstable();
        let mut asked: Vec<(u64, u64)> = vec![];
        for (a, b) in parts {
            match asked.last_mut() {
                Some(l) if a <= l.1 + (64 << 10) && b.max(l.1) - l.0 < 24 << 20 => l.1 = l.1.max(b),
                _ => asked.push((a, b)),
            }
        }
        let mut open = HashMap::new();
        for (a, b) in asked {
            let all = self.part(self.tiles + a, b - a)?;
            for e in found.iter().filter(|e| e.2 >= a && e.2 + e.3 <= b) {
                if let std::collections::hash_map::Entry::Vacant(v) = open.entry(e.2) {
                    v.insert(std::rc::Rc::new(unzipped(&all[(e.2 - a) as usize..(e.2 - a + e.3) as usize])?));
                }
            }
        }
        let side = 1u64 << (z - of);
        let mut out = HashMap::new();
        for (tx, ty) in (0..side * side).map(|n| (x * side + n % side, y * side + n / side)) {
            let id = number(z, tx, ty);
            if let Some(t) = found.iter().find(|e| e.0 <= id && id < e.0 + e.1).and_then(|e| open.get(&e.2)) {
                out.insert((tx, ty), t.clone());
            }
        }
        Ok(out)
    }
}

// ── Vector tiles ──

/// One thing of a tile: its layer, what is said of it, and its lines (or points), in 4096ths of the tile.
pub struct Thing {
    pub layer: String,
    pub said: HashMap<String, String>,
    /// 1: points, 2: lines, 3: areas.
    pub shape: u64,
    pub lines: Vec<Vec<(i64, i64)>>,
}

/// The fields of a message: the number of each, and what it holds.
fn fields(mut b: &[u8]) -> R<Vec<(u64, u64, &[u8])>> {
    let mut all = vec![];
    while !b.is_empty() {
        let k = varint(&mut b)?;
        let (n, held) = match k & 7 {
            0 => (varint(&mut b)?, &b[..0]),
            kind => {
                let long = match kind {
                    1 => 8,
                    2 => varint(&mut b)? as usize,
                    5 => 4,
                    _ => return Err("unknown field".into()),
                };
                if b.len() < long {
                    return Err("cut short".into());
                }
                let (held, rest) = b.split_at(long);
                b = rest;
                (0, held)
            }
        };
        all.push((k >> 3, n, held));
    }
    Ok(all)
}

pub fn things(tile: &[u8]) -> R<Vec<Thing>> {
    let mut all = vec![];
    for (_, _, layer) in fields(tile)?.into_iter().filter(|f| f.0 == 3) {
        let (mut name, mut keys, mut values, mut of, mut extent) = (String::new(), vec![], vec![], vec![], 4096);
        for (k, n, b) in fields(layer)? {
            let text = |b: &[u8]| String::from_utf8_lossy(b).into_owned();
            match k {
                1 => name = text(b),
                2 => of.push(b),
                3 => keys.push(text(b)),
                4 => values.push(match fields(b)?.first() {
                    Some((1, _, b)) => text(b),
                    Some((2, _, b)) => f32::from_le_bytes((*b).try_into()?).to_string(),
                    Some((3, _, b)) => f64::from_le_bytes((*b).try_into()?).to_string(),
                    Some((6, n, _)) => ((n >> 1) as i64 ^ -((n & 1) as i64)).to_string(),
                    Some((_, n, _)) => n.to_string(),
                    None => String::new(),
                }),
                5 => extent = n as i64,
                _ => (),
            }
        }
        for b in of {
            let mut t = Thing { layer: name.clone(), said: HashMap::new(), shape: 0, lines: vec![] };
            for (k, n, mut b) in fields(b)? {
                match k {
                    2 => {
                        while !b.is_empty() {
                            let (k, v) = (varint(&mut b)? as usize, varint(&mut b)? as usize);
                            t.said.insert(keys.get(k).ok_or("no key")?.clone(), values.get(v).ok_or("no value")?.clone());
                        }
                    }
                    3 => t.shape = n,
                    4 => {
                        let (mut x, mut y) = (0i64, 0i64);
                        while !b.is_empty() {
                            let c = varint(&mut b)?;
                            if c & 7 == 7 {
                                continue;
                            }
                            for _ in 0..c >> 3 {
                                let mut step = || varint(&mut b).map(|n| (n >> 1) as i64 ^ -((n & 1) as i64));
                                x += step()?;
                                y += step()?;
                                if c & 7 == 1 {
                                    t.lines.push(vec![]);
                                }
                                t.lines.last_mut().ok_or("no line")?.push((x * 4096 / extent, y * 4096 / extent));
                            }
                        }
                    }
                    _ => (),
                }
            }
            all.push(t);
        }
    }
    Ok(all)
}
