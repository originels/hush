//! Where an IP address probably is, and who runs its network: read in a file kept on this device.
//!
//! Nobody is asked about the address, so nobody learns which one is looked up. The file is made by the example
//! `make` from the lists « IP to City Lite » and « IP to ASN Lite » of DB-IP.com (CC BY 4.0), which come out each month.
//!
//! The file: `MAGIC`, how long its head is once packed (u32, little endian), the head, then the blocks, each packed
//! alone. The head says where every block is, so that only three or four are opened to answer.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::path::Path;

use miniz_oxide::deflate::compress_to_vec;
use miniz_oxide::inflate::decompress_to_vec_with_limit;
use serde::Serialize;

const MAGIC: &[u8; 8] = b"huship01";
/// How many ranges, and how many names, are packed together.
const RANGES: usize = 2048;
const NAMES: usize = 256;
/// Larger than any block or head: a file that says more is not one of ours.
const MOST: usize = 16 << 20;

#[derive(Debug, PartialEq, Clone, Copy)]
pub enum Fault {
    /// The file is not there, or the disk does not answer.
    Missing,
    /// It is not one of ours, or it is damaged.
    Unreadable,
}

/// Where a network says it is. Never an address: a city at best, and it can be the wrong one.
#[derive(Debug, Default, PartialEq, Clone, Serialize)]
pub struct Place {
    /// Two letters.
    pub country: String,
    pub region: String,
    pub city: String,
    pub lat: f64,
    pub lon: f64,
}

/// Who runs a network.
#[derive(Debug, Default, PartialEq, Clone, Serialize)]
pub struct Network {
    pub asn: u32,
    pub name: String,
}

#[derive(Debug, Default, PartialEq, Clone, Serialize)]
pub struct Found {
    pub place: Option<Place>,
    pub network: Option<Network>,
}

/// What an address is for. Only the public ones are somewhere.
#[derive(Debug, PartialEq, Clone, Copy, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Public,
    /// Inside a home or a company: the same is used in many places.
    Private,
    /// The device itself.
    Local,
    /// Kept for something else: examples, groups, tests.
    Reserved,
}

/// The address written there, if it is one. An IPv4 written as an IPv6 is the IPv4.
pub fn parse(text: &str) -> Option<IpAddr> {
    let t = text.trim();
    let t = t.strip_prefix('[').and_then(|t| t.strip_suffix(']')).unwrap_or(t);
    Some(t.parse::<IpAddr>().ok()?.to_canonical())
}

pub fn kind(ip: IpAddr) -> Kind {
    match ip.to_canonical() {
        IpAddr::V4(a) => {
            let [x, y, z, _] = a.octets();
            if a.is_loopback() || a.is_unspecified() {
                Kind::Local
            // the last: shared by the customers of an operator
            } else if a.is_private() || a.is_link_local() || x == 100 && y & 0xc0 == 64 {
                Kind::Private
            } else if a.is_documentation() || x == 0 || x >= 224 || x == 198 && y & 0xfe == 18 || (x, y, z) == (192, 0, 0) {
                Kind::Reserved
            } else {
                Kind::Public
            }
        }
        IpAddr::V6(a) => {
            let s = a.segments();
            if a.is_loopback() || a.is_unspecified() {
                Kind::Local
            } else if s[0] & 0xfe00 == 0xfc00 || s[0] & 0xffc0 == 0xfe80 {
                Kind::Private
            } else if s[0] & 0xe000 != 0x2000 || s[0] == 0x2001 && s[1] == 0xdb8 || s[0] == 0x3fff && s[1] < 0x1000 {
                Kind::Reserved
            } else {
                Kind::Public
            }
        }
    }
}

/// A list of ranges: the first address of each block, where the block is, and how long.
type Table = Vec<(u64, u64, usize)>;

/// The file, open.
pub struct Book {
    file: File,
    /// The month of the lists it was made from.
    pub year: u32,
    pub month: u32,
    /// Places of IPv4, of IPv6, networks of IPv4, of IPv6.
    ranges: [Table; 4],
    /// Places, networks: where each block of names is.
    names: [Vec<(u64, usize)>; 2],
}

impl Book {
    pub fn open(path: &Path) -> Result<Book, Fault> {
        let mut file = File::open(path).map_err(|_| Fault::Missing)?;
        let mut start = [0; 12];
        file.read_exact(&mut start).map_err(|_| Fault::Unreadable)?;
        let long = u32::from_le_bytes([start[8], start[9], start[10], start[11]]) as usize;
        if &start[..8] != MAGIC || long > MOST {
            return Err(Fault::Unreadable);
        }
        let head = part(&mut file, 12, long)?;
        read_head(&head, 12 + long as u64).map(|(year, month, ranges, names)| Book { file, year, month, ranges, names }).ok_or(Fault::Unreadable)
    }

    pub fn look(&mut self, ip: IpAddr) -> Result<Found, Fault> {
        let ip = ip.to_canonical();
        if kind(ip) != Kind::Public {
            return Ok(Found::default());
        }
        let (six, at) = match ip {
            IpAddr::V4(a) => (0, u64::from(u32::from(a))),
            IpAddr::V6(a) => (1, (u128::from(a) >> 64) as u64),
        };
        let place = match self.value(six, at)? {
            0 => None,
            n => Some(read_place(&self.name(0, n - 1)?).ok_or(Fault::Unreadable)?),
        };
        let network = match self.value(2 + six, at)? {
            0 => None,
            n => Some(read_network(&self.name(1, n - 1)?).ok_or(Fault::Unreadable)?),
        };
        Ok(Found { place, network })
    }

    /// The number written for the range this address is in. 0: nothing is known of it.
    fn value(&mut self, table: usize, at: u64) -> Result<usize, Fault> {
        let t = &self.ranges[table];
        let Some(&(first, from, long)) = t.partition_point(|b| b.0 <= at).checked_sub(1).map(|i| &t[i]) else { return Ok(0) };
        let b = part(&mut self.file, from, long)?;
        read_ranges(&b, first, at).ok_or(Fault::Unreadable)
    }

    fn name(&mut self, table: usize, n: usize) -> Result<Vec<u8>, Fault> {
        let &(from, long) = self.names[table].get(n / NAMES).ok_or(Fault::Unreadable)?;
        let b = part(&mut self.file, from, long)?;
        let mut b = &b[..];
        let mut skip = || {
            let n = usize::try_from(varint(&mut b)?).ok()?;
            let (one, rest) = b.split_at_checked(n)?;
            b = rest;
            Some(one)
        };
        for _ in 0..n % NAMES {
            skip().ok_or(Fault::Unreadable)?;
        }
        skip().map(<[u8]>::to_vec).ok_or(Fault::Unreadable)
    }
}

/// What makes the file: ranges as (first address, number of what is known), in order, from address 0.
#[derive(Default)]
pub struct Maker {
    pub year: u32,
    pub month: u32,
    /// Places of IPv4, of IPv6, networks of IPv4, of IPv6. IPv6 are cut to their first 64 bits. 0: nothing is known.
    pub ranges: [Vec<(u64, u32)>; 4],
    pub places: Vec<Place>,
    pub networks: Vec<Network>,
}

impl Maker {
    pub fn pack(&self) -> Vec<u8> {
        let (mut head, mut body) = (vec![], vec![]);
        put(&mut head, self.year.into());
        put(&mut head, self.month.into());
        for t in &self.ranges {
            put(&mut head, t.chunks(RANGES).len() as u64);
            let mut before = 0;
            for c in t.chunks(RANGES) {
                let packed = compress_to_vec(&ranges(c), 9);
                put(&mut head, c[0].0 - before);
                put(&mut head, packed.len() as u64);
                before = c[0].0;
                body.extend(packed);
            }
        }
        let places: Vec<_> = self.places.iter().map(place).collect();
        let networks: Vec<_> = self.networks.iter().map(network).collect();
        for t in [&places, &networks] {
            put(&mut head, t.chunks(NAMES).len() as u64);
            for c in t.chunks(NAMES) {
                let mut b = vec![];
                for one in c {
                    put(&mut b, one.len() as u64);
                    b.extend(one);
                }
                let packed = compress_to_vec(&b, 9);
                put(&mut head, packed.len() as u64);
                body.extend(packed);
            }
        }
        let head = compress_to_vec(&head, 9);
        let mut all = MAGIC.to_vec();
        all.extend((head.len() as u32).to_le_bytes());
        all.extend(head);
        all.extend(body);
        all
    }
}

fn part(file: &mut File, from: u64, long: usize) -> Result<Vec<u8>, Fault> {
    if long > MOST {
        return Err(Fault::Unreadable);
    }
    let mut b = vec![0; long];
    file.seek(SeekFrom::Start(from)).map_err(|_| Fault::Missing)?;
    file.read_exact(&mut b).map_err(|_| Fault::Unreadable)?;
    decompress_to_vec_with_limit(&b, MOST).map_err(|_| Fault::Unreadable)
}

type Head = (u32, u32, [Table; 4], [Vec<(u64, usize)>; 2]);

fn read_head(mut b: &[u8], mut at: u64) -> Option<Head> {
    let b = &mut b;
    let (year, month) = (varint(b)?.try_into().ok()?, varint(b)?.try_into().ok()?);
    let mut next = |b: &mut &[u8]| {
        let long = varint(b)?;
        let from = at;
        at = at.checked_add(long)?;
        Some((from, usize::try_from(long).ok()?))
    };
    let mut ranges: [Table; 4] = Default::default();
    for t in &mut ranges {
        let mut first = 0u64;
        for _ in 0..varint(b)? {
            first = first.checked_add(varint(b)?)?;
            let (from, long) = next(b)?;
            t.push((first, from, long));
        }
    }
    let mut names: [Vec<_>; 2] = Default::default();
    for t in &mut names {
        for _ in 0..varint(b)? {
            t.push(next(b)?);
        }
    }
    Some((year, month, ranges, names))
}

/// The steps from one range to the next, then their numbers. A step is nearly always round: how many zeros it ends
/// with, then the rest.
fn ranges(c: &[(u64, u32)]) -> Vec<u8> {
    let (mut zeros, mut steps, mut numbers) = (vec![], vec![], vec![]);
    for (i, (first, n)) in c.iter().enumerate() {
        if i > 0 {
            let step = first - c[i - 1].0;
            zeros.push(step.trailing_zeros() as u8);
            put(&mut steps, step >> step.trailing_zeros());
        }
        put(&mut numbers, (*n).into());
    }
    let mut b = vec![];
    put(&mut b, c.len() as u64);
    put(&mut b, steps.len() as u64);
    b.extend(zeros);
    b.extend(steps);
    b.extend(numbers);
    b
}

fn read_ranges(mut b: &[u8], mut first: u64, at: u64) -> Option<usize> {
    let n = usize::try_from(varint(&mut b)?).ok()?;
    let long = usize::try_from(varint(&mut b)?).ok()?;
    let (zeros, rest) = b.split_at_checked(n.checked_sub(1)?)?;
    let (mut steps, mut numbers) = rest.split_at_checked(long)?;
    let mut in_ = 0;
    for z in zeros {
        first = first.checked_add(varint(&mut steps)?.checked_mul(1u64.checked_shl((*z).into())?)?)?;
        if first > at {
            break;
        }
        in_ += 1;
    }
    for _ in 0..in_ {
        varint(&mut numbers)?;
    }
    usize::try_from(varint(&mut numbers)?).ok()
}

fn place(p: &Place) -> Vec<u8> {
    let deg = |d: f64, most: f64| ((d + most) * 1000.).round() as u64;
    let mut b = p.country.as_bytes().to_vec();
    b.resize(2, b' ');
    put(&mut b, deg(p.lat, 90.));
    put(&mut b, deg(p.lon, 180.));
    put(&mut b, p.region.len() as u64);
    b.extend(p.region.as_bytes());
    b.extend(p.city.as_bytes());
    b
}

fn read_place(b: &[u8]) -> Option<Place> {
    let (country, mut b) = b.split_at_checked(2)?;
    let mut deg = |most: f64| Some((varint(&mut b)? as f64 - most * 1000.) / 1000.).filter(|d| d.abs() <= most);
    let (lat, lon) = (deg(90.)?, deg(180.)?);
    let long = usize::try_from(varint(&mut b)?).ok()?;
    let (region, city) = b.split_at_checked(long)?;
    let text = |b: &[u8]| Some(std::str::from_utf8(b).ok()?.trim().to_string());
    Some(Place { country: text(country)?, region: text(region)?, city: text(city)?, lat, lon })
}

fn network(n: &Network) -> Vec<u8> {
    let mut b = vec![];
    put(&mut b, n.asn.into());
    b.extend(n.name.as_bytes());
    b
}

fn read_network(mut b: &[u8]) -> Option<Network> {
    let asn = varint(&mut b)?.try_into().ok()?;
    Some(Network { asn, name: std::str::from_utf8(b).ok()?.into() })
}

fn put(b: &mut Vec<u8>, mut n: u64) {
    while n >= 128 {
        b.push(n as u8 | 128);
        n >>= 7;
    }
    b.push(n as u8);
}

fn varint(b: &mut &[u8]) -> Option<u64> {
    let mut n = 0u64;
    for i in 0..10 {
        let (first, rest) = b.split_first()?;
        *b = rest;
        n |= u64::from(first & 127).checked_shl(7 * i)?;
        if first & 128 == 0 {
            return Some(n);
        }
    }
    None
}

/// The first address of a range, as it is written: for the examples and the tests.
pub fn shown(six: bool, at: u64) -> IpAddr {
    if six {
        Ipv6Addr::from(u128::from(at) << 64).into()
    } else {
        Ipv4Addr::from(at as u32).into()
    }
}

#[cfg(test)]
mod tests;
