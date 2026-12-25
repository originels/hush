//! The numbers of the houses, from the lists the countries publish: files of their own, where they do. A piece has the
//! streets of a tile of zoom 12, each with its town and its doors. What was written is compared here, and goes nowhere.

use super::find::{bare, far_from, house, key, street_ways, At, Found, APART, FARTHER};
use super::piece::{read_signed, read_varint, signed, varint};
use super::{Fault, Streets, DOORS};

/// A street of a town, and its doors: the number, and where it is in the piece.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Road {
    pub name: String,
    pub town: String,
    pub doors: Vec<(String, i32, i32)>,
}

/// The digits a number starts with, and what comes after. None: it does not start with one, or a zero would be lost.
fn split(number: &str) -> Option<(u32, &str)> {
    let long = number.find(|c: char| !c.is_ascii_digit()).unwrap_or(number.len());
    let (n, rest) = number.split_at(long);
    (!n.is_empty() && n.len() < 10 && (n == "0" || !n.starts_with('0'))).then(|| n.parse().ok()).flatten().map(|n| (n, rest))
}

/// The names, then the numbers, then where they are: each part looks like itself, and packs better. The two sides of a
/// street follow each other.
pub(crate) fn write(b: &mut Vec<u8>, roads: &[Road]) {
    let mut names: Vec<&str> = roads.iter().flat_map(|r| [&r.name[..], &r.town[..]]).collect();
    names.sort_unstable();
    names.dedup();
    varint(b, names.len() as u64);
    for n in &names {
        varint(b, n.len() as u64);
        b.extend(n.as_bytes());
    }
    let at = |n: &str| names.binary_search(&n).unwrap_or(0) as u64;
    let mut sorted: Vec<(&Road, Vec<&(String, i32, i32)>)> = roads.iter().map(|r| (r, r.doors.iter().collect())).collect();
    sorted.sort_by_key(|(r, _)| (&r.town, &r.name));
    varint(b, sorted.len() as u64);
    for (r, doors) in &mut sorted {
        varint(b, at(&r.town));
        varint(b, at(&r.name));
        varint(b, doors.len() as u64);
        doors.sort_by_key(|d| (split(&d.0).map(|(n, rest)| (n & 1, n, rest)), &d.0));
    }
    for (_, doors) in &sorted {
        let mut last = 0i64;
        for d in doors {
            // the step from the one before, and whether there is something after the digits
            let (n, rest) = split(&d.0).map_or((0, &d.0[..]), |(n, rest)| (i64::from(n), rest));
            let step = n - last;
            varint(b, (((step << 1) ^ (step >> 63)) as u64) << 1 | u64::from(!rest.is_empty() || split(&d.0).is_none()));
            if !rest.is_empty() || split(&d.0).is_none() {
                varint(b, (rest.len() as u64) << 1 | u64::from(split(&d.0).is_none()));
                b.extend(rest.as_bytes());
            }
            last = n;
        }
    }
    let (mut x, mut y) = (0, 0);
    for d in sorted.iter().flat_map(|(_, doors)| doors) {
        signed(b, d.1 - x);
        signed(b, d.2 - y);
        (x, y) = (d.1, d.2);
    }
}

pub(crate) fn read(b: &mut &[u8]) -> Option<Vec<Road>> {
    let word = |b: &mut &[u8], long: u64| {
        let (n, rest) = b.split_at_checked(usize::try_from(long).ok()?)?;
        *b = rest;
        Some(std::str::from_utf8(n).ok()?.to_string())
    };
    let names = (0..read_varint(b)?).map(|_| { let long = read_varint(b)?; word(b, long) }).collect::<Option<Vec<_>>>()?;
    let named = |b: &mut &[u8]| names.get(usize::try_from(read_varint(b)?).ok()?).cloned();
    let mut all = (0..read_varint(b)?).map(|_| Some((Road { town: named(b)?, name: named(b)?, doors: vec![] }, read_varint(b)?))).collect::<Option<Vec<_>>>()?;
    for (r, many) in &mut all {
        let mut last = 0i64;
        for _ in 0..*many {
            let n = read_varint(b)?;
            let step = n >> 1;
            let n_ = last.checked_add((step >> 1) as i64 ^ -((step & 1) as i64)).filter(|n| (0..1 << 32).contains(n))?;
            let number = if n & 1 == 0 {
                n_.to_string()
            } else {
                let long = read_varint(b)?;
                let rest = word(b, long >> 1)?;
                if long & 1 == 1 { rest } else { format!("{n_}{rest}") }
            };
            r.doors.push((number, 0, 0));
            last = n_;
        }
    }
    let (mut x, mut y) = (0i32, 0i32);
    for d in all.iter_mut().flat_map(|(r, _)| &mut r.doors) {
        x = x.checked_add(read_signed(b)?)?;
        y = y.checked_add(read_signed(b)?)?;
        (d.1, d.2) = (x, y);
    }
    Some(all.into_iter().map(|a| a.0).collect())
}

/// A street that goes by the name, once its doors are in tiles of the whole world.
struct Seen {
    way: usize,
    name: String,
    /// It is in the town that was written.
    ours: bool,
    doors: Vec<(String, At)>,
}

/// « 12 bis », « 12B », « 12-bis »: the same.
fn plain(number: &str, fold: fn(&str) -> String) -> String {
    fold(number).replace(' ', "")
}

/// How well a door of a list goes with a number, the best first: the same; the first of two (« 15/17 »); between the two.
fn goes(door: &str, wanted: &str, fold: fn(&str) -> String) -> Option<u8> {
    if plain(door, fold) == wanted {
        return Some(0);
    }
    let (first, second) = door.split_once(['/', '-'])?;
    if plain(first, fold) == wanted {
        return Some(1);
    }
    let digits = |s: &str| s.trim_end_matches(char::is_alphabetic).parse::<u32>().ok();
    let (a, b, w) = (digits(first)?, digits(second)?, wanted.parse::<u32>().ok()?);
    // « 10/1 » is a building of the 10, and « 5-120 » a house of the block 5
    let far = if door.contains('/') { 6 } else { 40 };
    (a < w && w <= b && b - a <= far && a % 2 == w % 2 && a % 2 == b % 2).then_some(2)
}

impl Streets {
    /// The door of an address, or its street when the number is not in the list. `value`: all that was written, where its
    /// town may be, and the number (« 12, rue Nerval, Lyon »).
    pub fn door(&self, street: &str, value: &str, city: &str, (lat, lon): At, km: f64, fold: fn(&str) -> String) -> Result<Found, Fault> {
        let ways = street_ways(street, fold);
        if ways.is_empty() || !(lat.abs() < 85.0 && lon.abs() <= 180.0) {
            return Ok(Found::None);
        }
        let (middle, tile, far) = far_from((lat, lon), DOORS[0]);
        let km = km.clamp(1.0, 14.0);
        let n = f64::from(1u32 << DOORS[0]);
        let reach = km / tile;
        let (before, after) = value.split_once(street).unwrap_or(("", value));
        let mut wanted = house(street);
        if wanted.is_empty() {
            wanted = before.trim_end_matches([' ', ',']).rsplit([',', '\n']).next().map(house).unwrap_or_default();
        }
        let towns: Vec<String> = [before, after, city].iter().map(|t| fold(t)).filter(|t| !t.is_empty()).collect();
        // « Paris 12e Arrondissement » is in « Paris »
        let ours = |t: &str| { let t = format!(" {} ", fold(t)); towns.iter().any(|o| t.contains(&format!(" {o} ")) || format!(" {o} ").contains(&t)) };
        let mut rows = vec![];
        for y in (middle.1 - reach).max(0.0) as u32..=(middle.1 + reach).min(n - 1.0) as u32 {
            // only the tiles the circle touches
            let up = (f64::from(y) - middle.1).max(middle.1 - f64::from(y) - 1.0).max(0.0);
            let side = (reach * reach - up * up).max(0.0).sqrt();
            rows.push((y, (middle.0 - side).max(0.0) as u32, (middle.0 + side).min(n - 1.0) as u32));
        }
        let read = std::thread::scope(|s| {
            let asked: Vec<_> = rows.iter().map(|&(y, a, b)| s.spawn(move || self.row(DOORS[0], y, a, b).map(|p| (y, a, p)))).collect();
            asked.into_iter().map(|t| t.join().unwrap_or(Err(Fault::Unreadable))).collect::<Result<Vec<_>, _>>()
        })?;
        let mut seen = vec![];
        for (y, a, pieces) in read {
            for (x, p) in (a..).zip(pieces) {
                for r in p.into_iter().flat_map(|p| p.roads) {
                    let k = key(&r.name, fold);
                    let short = bare(&k);
                    // the whole name first
                    let way = ways.iter().position(|w| *w == k).or_else(|| ways.iter().position(|w| Some(w) == short.as_ref()).map(|n| n + ways.len()));
                    let Some(way) = way else { continue };
                    let doors = r.doors.into_iter().map(|(d, dx, dy)| (d, (f64::from(x) + f64::from(dx) / 4096.0, f64::from(y) + f64::from(dy) / 4096.0))).collect();
                    seen.push(Seen { way, ours: ours(&r.town), name: r.name, doors });
                }
            }
        }
        Ok(choose(seen, &wanted, tile, &far, km, fold, n))
    }
}

fn choose(mut seen: Vec<Seen>, wanted: &[String], tile: f64, far: &dyn Fn(At) -> f64, km: f64, fold: fn(&str) -> String, n: f64) -> Found {
    // in the town that was written, if it is there
    if seen.iter().any(|s| s.ours) {
        seen.retain(|s| s.ours);
    }
    let Some(way) = seen.iter().map(|s| s.way).min() else { return Found::None };
    seen.retain(|s| s.way == way);
    let mut streets: Vec<Vec<Seen>> = vec![];
    for s in seen {
        let near = |o: &Seen| o.doors.iter().any(|a| s.doors.iter().any(|b| (a.1 .0 - b.1 .0).hypot(a.1 .1 - b.1 .1) * tile <= APART));
        let (with, mut rest): (Vec<_>, Vec<_>) = streets.into_iter().partition(|g| g.iter().any(near));
        let mut one: Vec<Seen> = with.into_iter().flatten().collect();
        one.push(s);
        rest.push(one);
        streets = rest;
    }
    let mut all: Vec<(f64, At, String, Option<String>)> = streets
        .into_iter()
        .filter_map(|g| {
            let doors: Vec<&(String, At)> = g.iter().flat_map(|s| &s.doors).collect();
            let exact = wanted.iter().find_map(|w| {
                let w = plain(w, fold);
                doors.iter().filter_map(|d| Some((goes(&d.0, &w, fold)?, d))).min_by_key(|d| d.0).map(|d| d.1)
            });
            let at = match exact {
                Some(d) => d.1,
                // the door the nearest to the middle of the others
                None => {
                    let many = doors.len().max(1) as f64;
                    let m = doors.iter().fold((0.0, 0.0), |m, d| (m.0 + d.1 .0 / many, m.1 + d.1 .1 / many));
                    let off = |a: At| (a.0 - m.0).hypot(a.1 - m.1);
                    doors.iter().map(|d| d.1).min_by(|a, b| off(*a).total_cmp(&off(*b)))?
                }
            };
            Some((far(at), at, g[0].name.clone(), exact.map(|d| d.0.clone())))
        })
        .filter(|s| s.0 <= km * 1.1)
        .collect();
    // one of them has the number: it is that one
    if all.iter().any(|s| s.3.is_some()) {
        all.retain(|s| s.3.is_some());
    }
    all.sort_by(|a, b| a.0.total_cmp(&b.0));
    match all.as_slice() {
        [] => Found::None,
        [first, second, ..] if second.0 < first.0 * FARTHER => Found::Many,
        [(_, at, name, number), ..] => Found::on(*at, n, name.clone(), number.clone()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bind, Piece};

    fn low(s: &str) -> String {
        s.to_lowercase().replace(['é', 'É'], "e").replace(['\'', '-', '.'], " ").split_whitespace().collect::<Vec<_>>().join(" ")
    }
    fn road(name: &str, town: &str, doors: &[(&str, i32, i32)]) -> Road {
        Road { name: name.into(), town: town.into(), doors: doors.iter().map(|d| (d.0.into(), d.1, d.2)).collect() }
    }

    #[test]
    fn doors_are_the_same_once_unpacked() {
        let p = Piece { roads: vec![road("Quai Altora", "Lyon", &[("2", 9, 4000), ("4bis", 12, 3990), ("1", 0, 1), ("", 5, 5), ("B12", 7, 7), ("007", 1, 1), ("4294967296", 3, 3)]), road("Quai Altora", "Bron", &[("1", 100, 100)])], ..Piece::default() };
        let mut back = Piece::unpack(&p.pack()).unwrap();
        let sorted = |p: &mut Piece| { p.roads.sort_by(|a, b| a.town.cmp(&b.town)); p.roads.iter_mut().for_each(|r| r.doors.sort()); };
        let mut p = p;
        sorted(&mut p);
        sorted(&mut back);
        assert_eq!(p, back);
        for n in 0..p.pack().len() {
            assert_eq!(Piece::unpack(&p.pack()[..n]), None);
        }
    }

    #[test]
    fn a_door_with_two_numbers() {
        for (door, wanted, goes_) in [("15", "15", Some(0)), ("15/17", "15", Some(1)), ("12-bis", "12bis", Some(0)), ("15/17", "17", Some(2)), ("111-115", "113", Some(2)), ("111-115", "112", None), ("137-143a", "143", Some(2)),
            ("10/1", "1", None), ("10/1", "10", Some(1)), ("1/17", "17", None), ("5-121", "7", None), ("15a", "15", None), ("b-c", "7", None)] {
            assert_eq!(goes(door, wanted, |s| low(s).replace('/', " ")), goes_, "{door} {wanted}");
        }
    }

    #[test]
    fn the_door_of_an_address() {
        let seen = |name: &str, ours, doors: &[(&str, f64, f64)]| Seen { way: 0, name: name.into(), ours, doors: doors.iter().map(|d| (d.0.to_string(), (d.1, d.2))).collect() };
        // the middle of the city is at 100, 100, and a tile is 1 km wide
        let far = |p: At| (p.0 - 100.0).hypot(p.1 - 100.0);
        let told = |s: Vec<Seen>, n: &str| match choose(s, &house(n), 1.0, &far, 5.0, low, 4096.0) {
            Found::At { number, .. } => number.unwrap_or("?".into()),
            f => format!("{f:?}"),
        };
        let quay = || seen("Quai", true, &[("2", 101.0, 100.0), ("4bis", 101.1, 100.0), ("6", 101.2, 100.0)]);
        assert_eq!(told(vec![quay()], "6 quai Altora"), "6");
        assert_eq!(told(vec![quay()], "4 bis quai Altora"), "4bis");
        assert_eq!(told(vec![quay()], "4B quai Altora"), "?");
        assert_eq!(told(vec![quay()], "8 quai Altora"), "?");
        assert_eq!(told(vec![], "8 quai Altora"), "None");
        // the same name in the next town, nearer: the town that was written says which
        assert_eq!(told(vec![quay(), seen("Quai", false, &[("6", 99.9, 100.0), ("8", 99.9, 100.0)])], "8 quai Altora"), "?");
        // none is ours, and only one has the number; then both
        assert_eq!(told(vec![seen("Quai", false, &[("6", 101.0, 100.0)]), seen("Quai", false, &[("8", 98.5, 100.0)])], "8 quai Altora"), "8");
        assert_eq!(told(vec![seen("Quai", false, &[("8", 101.0, 100.0)]), seen("Quai", false, &[("8", 98.5, 100.0)])], "8 quai Altora"), "Many");
    }

    #[test]
    fn a_piece_without_doors_is_as_before() {
        assert!(!bind((1, 1), &DOORS, |_, _, _| None).is_empty());
        assert_eq!(Piece::unpack(&Piece::default().pack()), Some(Piece::default()));
    }
}
