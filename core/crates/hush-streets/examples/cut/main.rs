//! Cuts the streets of the world out of a map, into the files Hush reads.
//!
//!     cargo run --release -p hush-streets --example cut -- <map> <folder> <how many at once> [buildings] < files.txt
//!
//! `map`: the address of a PMTiles map of Protomaps (https://maps.protomaps.com/builds), made from OpenStreetMap, whose
//! licence (ODbL) asks to say « © OpenStreetMap » wherever it is drawn. Each line of what it reads is a file to make, then
//! its zones, which are tiles of zoom 8: « pt/15-12 121-98 121-97 ». `folder/zones.json` says what was made.

mod source;

use std::collections::HashMap;
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};

use hush_streets::{bind, Building, Kind, Line, Piece, Place, Zones, BUILT, LEVELS};
use source::{things, Source, Thing, R};

/// What Hush draws of a thing. None: it does not.
fn kind(t: &Thing, z: u32) -> Option<Kind> {
    let said = |k: &str| t.said.get(k).map_or("", |s| &s[..]);
    let (of, detail) = (said("kind"), said("kind_detail"));
    Some(match (&t.layer[..], t.shape) {
        ("water", 3) if of != "swimming_pool" && of != "fountain" => Kind::Water,
        ("water", 2) if matches!(of, "river" | "canal") || z > 12 && of == "stream" => Kind::River,
        ("landuse", 3) if matches!(of, "park" | "garden" | "forest" | "wood" | "village_green" | "golf_course" | "cemetery" | "zoo" | "recreation_ground") => Kind::Green,
        ("boundaries", 2) if of == "country" => Kind::Border,
        ("roads", 2) => match of {
            "highway" => Kind::Highway,
            "major_road" if detail.starts_with("trunk") => Kind::Highway,
            "major_road" if detail.starts_with("tertiary") => Kind::Medium,
            "major_road" => Kind::Major,
            "minor_road" if matches!(detail, "residential" | "unclassified" | "road") || z > 12 && detail == "service" => Kind::Minor,
            "other" if detail == "living_street" => Kind::Minor,
            "path" if z > 12 && matches!(detail, "pedestrian" | "footway" | "cycleway" | "path" | "steps" | "track" | "bridleway") => Kind::Path,
            "rail" if matches!(detail, "rail" | "light_rail" | "narrow_gauge" | "tram" | "funicular") => Kind::Rail,
            _ => return None,
        },
        ("places", 1) => match detail {
            "village" | "suburb" | "quarter" | "borough" => Kind::Village,
            "neighbourhood" | "hamlet" => Kind::Hamlet,
            _ => return None,
        },
        _ => return None,
    })
}

fn piece(tile: &[u8], z: u32) -> R<Piece> {
    let mut p = Piece::default();
    for t in things(tile)? {
        let Some(kind) = kind(&t, z) else { continue };
        let name = t.said.get("name").cloned().unwrap_or_default();
        if t.shape == 1 {
            let at = t.lines.first().and_then(|l| l.first()).filter(|p| (0..4096).contains(&p.0) && (0..4096).contains(&p.1));
            if let Some(at) = at.filter(|_| !name.is_empty()) {
                p.places.push(Place { kind, name, x: at.0 as i32, y: at.1 as i32 });
            }
            continue;
        }
        let least = if t.shape == 3 { 3 } else { 2 };
        // the names of railways are those of their tracks
        let named = if t.shape == 3 || kind == Kind::Rail { String::new() } else { name };
        p.lines.extend(t.lines.iter().filter(|l| l.len() >= least).map(|l| Line { kind, name: named.clone(), points: l.iter().map(|p| (p.0 as i32, p.1 as i32)).collect() }));
    }
    p.lines.sort_by_key(|l| l.kind);
    Ok(p)
}

/// Whether something of it is worth coming closer for.
fn has_streets(p: &Piece) -> bool {
    p.lines.iter().any(|l| matches!(l.kind, Kind::Path | Kind::Minor | Kind::Medium | Kind::Major | Kind::Highway))
}

/// None: there is no street there.
fn zone(source: &mut Source, x: u32, y: u32) -> R<Option<Vec<u8>>> {
    let mut all = HashMap::new();
    for z in LEVELS {
        for ((x, y), t) in source.under(8, x.into(), y.into(), z)? {
            all.insert((z, x as u32, y as u32), piece(&t, z)?);
        }
    }
    Ok(all.values().any(has_streets).then(|| bind((x, y), &LEVELS, |z, x, y| all.get(&(z, x, y)).cloned())))
}

/// The part of a ring that is in its tile. The next tile has the rest: its cut runs along the edge of both.
fn inside(mut ring: Vec<(i64, i64)>) -> Vec<(i64, i64)> {
    for (down, edge, above) in [(false, 0, true), (false, 4096, false), (true, 0, true), (true, 4096, false)] {
        let far = |p: (i64, i64)| (if down { p.1 } else { p.0 } - edge) * if above { 1 } else { -1 };
        let mut kept = vec![];
        for (k, b) in ring.iter().enumerate() {
            let (a, b) = (ring[(k + ring.len() - 1) % ring.len()], *b);
            let (from, to) = (far(a), far(b));
            if (from < 0) != (to < 0) {
                let at = |a: i64, b: i64| a + ((b - a) as f64 * from as f64 / (from - to) as f64).round() as i64;
                kept.push(if down { (at(a.0, b.0), edge) } else { (edge, at(a.1, b.1)) });
            }
            if to >= 0 {
                kept.push(b);
            }
        }
        ring = kept;
    }
    ring
}

/// Twice its area: above 0 for the walls of a building, below for those of a courtyard.
fn area(ring: &[(i64, i64)]) -> i64 {
    (0..ring.len()).map(|k| (ring[k], ring[(k + 1) % ring.len()])).map(|(a, b)| a.0 * b.1 - b.0 * a.1).sum()
}

/// What stands in a tile of zoom 15, as a quarter of a piece of zoom 14: only there is each building apart from the others.
fn quarter(tile: &[u8], right: i32, below: i32, to: &mut Piece) -> R<()> {
    let put = |ring: &[(i64, i64)]| {
        let mut ring: Vec<_> = ring.iter().map(|p| ((p.0 as i32 + right * 4096) >> 1, (p.1 as i32 + below * 4096) >> 1)).collect();
        ring.dedup();
        ring
    };
    // from the north to the south, as one hides the other; a tower after the building it is a part of
    let (mut whole, mut parts) = (vec![], vec![]);
    for t in things(tile)? {
        let said = |k: &str| t.said.get(k).map_or("", |s| &s[..]);
        let line = match (&t.layer[..], t.shape, said("kind"), said("kind_detail")) {
            ("roads", 2, _, "runway") => Some(Kind::Runway),
            ("roads", 2, _, "taxiway") => Some(Kind::Taxiway),
            ("roads", 2, _, "pier") => Some(Kind::Pier),
            _ => None,
        };
        if let Some(kind) = line {
            to.lines.extend(t.lines.iter().filter(|l| l.len() > 1).map(|l| Line { kind, name: String::new(), points: put(l) }));
        }
        if t.layer != "buildings" || t.shape != 3 || !said("kind").starts_with("building") {
            continue;
        }
        let metres = |k: &str| said(k).parse::<f64>().map_or(0, |h| h.round().clamp(0.0, 900.0) as u16);
        let mut kept = false;
        for l in &t.lines {
            let (turns, ring) = (area(l), inside(l.clone()));
            // under two square metres, it is not seen
            let fits = area(&ring).abs() > 40;
            if turns > 0 {
                kept = fits;
                if fits {
                    let to = if said("kind") == "building" { &mut whole } else { &mut parts };
                    to.push(Building { height: metres("height"), base: metres("min_height"), rings: vec![put(&ring)] });
                }
            } else if kept && fits {
                let to = if said("kind") == "building" { &mut whole } else { &mut parts };
                to.last_mut().expect("its walls came first").rings.push(put(&ring));
            }
        }
    }
    let around = |b: &Building| b.rings[0].iter().fold([i32::MAX, i32::MAX, 0, 0], |a, p| [a[0].min(p.0), a[1].min(p.1), a[2].max(p.0), a[3].max(p.1)]);
    let boxes: Vec<_> = whole.iter().map(around).collect();
    let mut all: Vec<_> = whole.into_iter().zip(&boxes).map(|(b, a)| ((a[3], 0, b.height), b)).collect();
    for p in parts {
        let a = around(&p);
        let of = boxes.iter().filter(|b| b[0] <= a[0] + 2 && b[1] <= a[1] + 2 && b[2] + 2 >= a[2] && b[3] + 2 >= a[3]).map(|b| b[3]).min();
        all.push(((of.unwrap_or(a[3]), a[3], p.height), p));
    }
    all.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.rings.cmp(&b.1.rings)));
    to.buildings.extend(all.into_iter().map(|b| b.1));
    Ok(())
}

/// None: there is no building there.
fn built(source: &mut Source, x: u32, y: u32) -> R<Option<Vec<u8>>> {
    let mut all: HashMap<(u32, u32), Piece> = HashMap::new();
    // by parts: a zone of them does not fit in the memory of a small machine
    for n in 0..16 {
        let mut tiles: Vec<_> = source.under(10, (x * 4 + n % 4).into(), (y * 4 + n / 4).into(), 15)?.into_iter().collect();
        // the southern quarters over the northern ones
        tiles.sort_by_key(|t| (t.0 .1, t.0 .0));
        for ((x, y), t) in tiles {
            quarter(&t, (x & 1) as i32, (y & 1) as i32, all.entry(((x >> 1) as u32, (y >> 1) as u32)).or_default())?;
        }
    }
    all.values_mut().for_each(|p| p.lines.sort_by_key(|l| l.kind));
    Ok(all.values().any(|p| !p.is_empty()).then(|| bind((x, y), &BUILT, |_, x, y| all.get(&(x, y)).cloned())))
}

type Cut = fn(&mut Source, u32, u32) -> R<Option<Vec<u8>>>;

fn main() -> R<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let (map, folder, at_once, zone): (_, _, _, Cut) = match &a[..] {
        [map, folder, at_once] => (map, folder, at_once, zone),
        [map, folder, at_once, what] if what == "buildings" => (map, folder, at_once, built),
        _ => return Err("cut <map> <folder> <how many at once> [buildings]".into()),
    };
    let folder = Path::new(folder);
    let mut sources = (0..at_once.parse()?).map(|_| Source::open(map)).collect::<R<Vec<_>>>()?;
    let mut zones = Zones { date: map.chars().filter(char::is_ascii_digit).collect(), ..Zones::default() };
    for line in std::io::stdin().lines() {
        let line = line?;
        let mut words = line.split_whitespace();
        let Some(name) = words.next() else { continue };
        let wanted = words.map(|w| w.split_once('-').and_then(|(x, y)| Some((x.parse().ok()?, y.parse().ok()?))).ok_or("a zone is « 121-98 »")).collect::<Result<Vec<(u32, u32)>, _>>()?;
        let next = AtomicUsize::new(0);
        let mut made: Vec<(usize, Vec<u8>)> = std::thread::scope(|s| {
            let work: Vec<_> = sources
                .iter_mut()
                .map(|source| {
                    s.spawn(|| {
                        let mut mine = vec![];
                        while let Some((n, (x, y))) = { let n = next.fetch_add(1, Ordering::Relaxed); wanted.get(n).map(|w| (n, *w)) } {
                            match zone(source, x, y) {
                                Ok(b) => mine.extend(b.map(|b| (n, b))),
                                Err(e) => return Err(format!("{x}-{y}: {e}")),
                            }
                        }
                        Ok(mine)
                    })
                })
                .collect();
            work.into_iter().map(|w| w.join().expect("a thread stopped")).collect::<Result<Vec<_>, _>>()
        })?
        .into_iter()
        .flatten()
        .collect();
        made.sort_by_key(|m| m.0);
        if made.is_empty() {
            println!("{name}: nothing there");
            continue;
        }
        let path = folder.join(format!("{name}.streets"));
        std::fs::create_dir_all(path.parent().ok_or("a name is « pt/15-12 »")?)?;
        let (mut file, mut at, mut list) = (std::fs::File::create(&path)?, 0u64, vec![]);
        for (n, b) in &made {
            file.write_all(b)?;
            list.push((wanted[*n].0, wanted[*n].1, at));
            at += b.len() as u64;
        }
        println!("{name}: {} zones, {:.1} MB", made.len(), at as f64 / 1e6);
        zones.zones.insert(name.into(), list);
    }
    std::fs::write(folder.join("zones.json"), serde_json::to_string(&zones)?)?;
    Ok(())
}
