//! Makes the files of the numbers of the houses:
//!
//!     cargo run --release --example doors -- <folder> <date>
//!
//! It reads what doors.py writes: « = map-addresses-20261216/fr-16-11 » begins a file; then a line for each door, those of a zone
//! together: the zone, the tile of zoom 12, the street, the town, the number, and where it is in the tile.

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{BufRead, BufWriter, Write};
use std::path::PathBuf;

use hush_streets::{bind, Piece, Road, Zones, DOORS};

type R<T> = Result<T, Box<dyn std::error::Error>>;
type Tile = (u32, u32);

#[derive(Default)]
struct Out {
    name: String,
    file: Option<BufWriter<File>>,
    at: u64,
    list: Vec<(u32, u32, u64)>,
    zone: Tile,
    /// By tile, then by town and street.
    tiles: BTreeMap<Tile, BTreeMap<(String, String), Vec<(String, i32, i32)>>>,
    doors: u64,
}

impl Out {
    fn end_zone(&mut self, folder: &std::path::Path) -> R<()> {
        let mut tiles = std::mem::take(&mut self.tiles);
        if tiles.is_empty() {
            return Ok(());
        }
        let pieces: BTreeMap<Tile, Piece> = std::mem::take(&mut tiles)
            .into_iter()
            .map(|(t, roads)| (t, Piece { roads: roads.into_iter().map(|((town, name), doors)| Road { name, town, doors }).collect(), ..Piece::default() }))
            .collect();
        let b = bind(self.zone, &DOORS, |_, x, y| pieces.get(&(x, y)).cloned());
        if self.file.is_none() {
            let path: PathBuf = folder.join(format!("{}.streets", self.name));
            std::fs::create_dir_all(path.parent().ok_or("a name is « fr/16-11 »")?)?;
            self.file = Some(BufWriter::new(File::create(path)?));
        }
        self.file.as_mut().expect("just made").write_all(&b)?;
        self.list.push((self.zone.0, self.zone.1, self.at));
        self.at += b.len() as u64;
        Ok(())
    }

    fn end(&mut self, folder: &std::path::Path, zones: &mut Zones) -> R<()> {
        self.end_zone(folder)?;
        if let Some(mut f) = self.file.take() {
            f.flush()?;
            println!("{}: {} zones, {} doors, {:.1} MB", self.name, self.list.len(), self.doors, self.at as f64 / 1e6);
            zones.zones.insert(self.name.clone(), std::mem::take(&mut self.list));
        }
        Ok(())
    }
}

fn main() -> R<()> {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let [folder, date] = &a[..] else { return Err("doors <folder> <date>".into()) };
    let folder = PathBuf::from(folder);
    let mut zones = Zones { date: date.clone(), ..Zones::default() };
    let mut out = Out::default();
    let tile = |w: &str| -> R<Tile> { let (x, y) = w.split_once('-').ok_or("a tile is « 121-98 »")?; Ok((x.parse()?, y.parse()?)) };
    for line in std::io::stdin().lock().lines() {
        let line = line?;
        if let Some(name) = line.strip_prefix("= ") {
            out.end(&folder, &mut zones)?;
            out = Out { name: name.into(), ..Out::default() };
            continue;
        }
        let w: Vec<&str> = line.split('\t').collect();
        let [zone, at, street, town, number, x, y] = w[..] else { return Err(format!("not a door: {line}").into()) };
        let zone = tile(zone)?;
        if zone != out.zone {
            out.end_zone(&folder)?;
            out.zone = zone;
        }
        out.doors += 1;
        out.tiles.entry(tile(at)?).or_default().entry((town.into(), street.into())).or_default().push((number.into(), x.parse()?, y.parse()?));
    }
    out.end(&folder, &mut zones)?;
    std::fs::create_dir_all(&folder)?;
    std::fs::write(folder.join("zones.json"), serde_json::to_string(&zones)?)?;
    Ok(())
}
