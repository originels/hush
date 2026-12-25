//! Cuts the streets of some zones out of a map of the world, into the files Hush reads.
//!
//!     cargo run --release -p hush-streets --example cut -- <map> <folder> <release> <zone>…
//!
//! `map`: the address of a PMTiles map of Protomaps (https://maps.protomaps.com/builds), made from OpenStreetMap, whose
//! licence (ODbL) asks to say « © OpenStreetMap » wherever it is drawn. `release`: the country (« pt »). `zone`: « 121-98 »,
//! a tile of zoom 8. Each gives one file in `folder/release`; `folder/zones/zones.json` says which there are.

mod source;

use std::collections::HashMap;
use std::path::Path;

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

fn main() -> R<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let [map, folder, release, wanted @ ..] = &a[..] else { return Err("cut <map> <folder> <release> <zone>…".into()) };
    let (folder, mut source) = (Path::new(folder), Source::open(map)?);
    let list = folder.join("zones/zones.json");
    let mut zones: Zones = std::fs::read(&list).ok().map(|b| serde_json::from_slice(&b)).transpose()?.unwrap_or_default();
    zones.date = map.chars().filter(char::is_ascii_digit).collect();
    std::fs::create_dir_all(folder.join("zones"))?;
    std::fs::create_dir_all(folder.join(release))?;
    for w in wanted {
        let (x, y) = w.split_once('-').ok_or("a zone is « 121-98 »")?;
        let zone: (u32, u32) = (x.parse()?, y.parse()?);
        let mut all = HashMap::new();
        for z in LEVELS {
            for ((x, y), t) in source.under(8, zone.0.into(), zone.1.into(), z)? {
                all.insert((z, x as u32, y as u32), piece(&t, z)?);
            }
        }
        let b = bind(zone, |z, x, y| all.get(&(z, x, y)).cloned());
        std::fs::write(folder.join(release).join(format!("{w}.streets")), &b)?;
        println!("{release}/{w}: {} pieces, {:.1} MB", all.len(), b.len() as f64 / 1e6);
        // a zone is in one release only
        for l in zones.zones.values_mut() {
            l.retain(|z| *z != zone);
        }
        zones.zones.entry(release.clone()).or_default().push(zone);
    }
    std::fs::write(&list, serde_json::to_string(&zones)?)?;
    Ok(())
}
