//! Cuts the streets of the world out of a map, into the files Hush reads.
//!
//!     cargo run --release -p hush-streets --example cut -- <map> <folder> <how many at once> < files.txt
//!
//! `map`: the address of a PMTiles map of Protomaps (https://maps.protomaps.com/builds), made from OpenStreetMap, whose
//! licence (ODbL) asks to say « © OpenStreetMap » wherever it is drawn. Each line of what it reads is a file to make, then
//! its zones, which are tiles of zoom 8: « pt/15-12 121-98 121-97 ». `folder/zones.json` says what was made.

mod source;

use std::collections::HashMap;
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};

use hush_streets::{bind, Kind, Line, Piece, Place, Zones, LEVELS};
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
    Ok(all.values().any(has_streets).then(|| bind((x, y), |z, x, y| all.get(&(z, x, y)).cloned())))
}

fn main() -> R<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let [map, folder, at_once] = &a[..] else { return Err("cut <map> <folder> <how many at once>".into()) };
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
            println!("{name}: no street");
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
