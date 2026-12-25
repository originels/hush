//! The streets under the places of a project, from the releases of its GitHub.
//!
//! The Earth is cut into zones of about 100 km: the tiles of zoom 8 of the usual map of the Web. The zones of a
//! country that are near each other follow one another in a file; `zones.json`, in the release « map-lists », says which
//! there are and where each begins. A zone is made of small pieces (piece.rs), and starts with where each one is: only
//! those in sight are asked for, as parts of the file. Nothing is written on the disk.
//!
//! The requests say nothing of whoever makes them, but GitHub sees the address they come from, and could tell from the
//! pieces which streets are looked at: Hush asks before the first one.

mod doors;
mod find;
mod piece;

use std::collections::{BTreeMap, HashMap};
use std::io::Read;
use std::ops::Range;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use ureq::ResponseExt;

pub use doors::Road;
pub use find::Found;
pub use piece::{Building, Kind, Label, Line, Piece, Place};

/// Where the streets are: the releases « map-… » of https://github.com/originels/hush, made by its folder `streets`.
/// It can be replaced when compiling, to try others. Empty: this copy of Hush has none, and does not speak of them.
const FROM: &str = match option_env!("HUSH_STREETS_FROM") {
    Some(u) => u,
    None => "https://github.com/originels/hush/releases/download/",
};

/// The zooms the pieces are cut at. Between two of them, the nearest is drawn larger or smaller.
pub const LEVELS: [u32; 4] = [8, 10, 12, 14];
/// Those of the buildings, which are only seen from near.
pub const BUILT: [u32; 1] = [14];
/// That of the numbers of the houses, which are only looked for.
pub const DOORS: [u32; 1] = [12];
const ZONE: u32 = 8;
const MAGIC: &[u8; 8] = b"hushst01";
/// What is read of a file at first: more than what comes before its pieces, nearly always.
const START: u64 = 16 << 10;
/// Larger than any piece, or than what comes before them: a file that says more is not one of ours.
const MOST: u64 = 8 << 20;
/// GitHub gives an address that is good for an hour.
const GOOD: Duration = Duration::from_secs(40 * 60);

#[derive(Debug, PartialEq, Clone, Copy)]
pub enum Fault {
    /// GitHub does not answer.
    Unreachable,
    /// What arrived cannot be read.
    Unreadable,
}

impl Fault {
    pub fn code(&self) -> &'static str {
        match self {
            Fault::Unreachable => "unreachable",
            Fault::Unreadable => "unreadable",
        }
    }
}

/// The zones there are, by file (« map-streets-20261224/pt-15-12 »: the release, then the name): each with where it begins in it.
#[derive(Serialize, Deserialize, Default, Clone)]
pub struct Zones {
    /// The day of the map they were cut from.
    pub date: String,
    pub zones: BTreeMap<String, Vec<(u32, u32, u64)>>,
}

/// Writes a zone: its pieces, by level, from north to south then from west to east. None: there is nothing but land.
pub fn bind(zone: (u32, u32), levels: &[u32], piece: impl Fn(u32, u32, u32) -> Option<Piece>) -> Vec<u8> {
    let (mut sizes, mut pieces) = (vec![], vec![]);
    for &z in levels {
        let side = 1 << (z - ZONE);
        for (x, y) in (0..side * side).map(|n| (zone.0 * side + n % side, zone.1 * side + n / side)) {
            let p = piece(z, x, y).filter(|p| !p.is_empty()).map(|p| p.pack()).unwrap_or_default();
            piece::varint(&mut sizes, p.len() as u64);
            pieces.extend(p);
        }
    }
    let sizes = miniz_oxide::deflate::compress_to_vec(&sizes, 10);
    let mut all = MAGIC.to_vec();
    all.extend((sizes.len() as u32).to_le_bytes());
    all.extend(sizes);
    all.extend(pieces);
    all
}

/// Where each piece of a zone is, from its beginning.
struct Bound(Vec<Range<u64>>);

impl Bound {
    /// How long what comes before the pieces is.
    fn long(start: &[u8]) -> Result<u64, Fault> {
        match start.split_at_checked(12) {
            Some((h, _)) if h[..8] == *MAGIC => Ok(12 + u64::from(u32::from_le_bytes([h[8], h[9], h[10], h[11]]))),
            _ => Err(Fault::Unreadable),
        }
    }

    fn read(start: &[u8], levels: &[u32]) -> Result<Bound, Fault> {
        let long = Self::long(start)?;
        let sizes = start.get(12..long as usize).ok_or(Fault::Unreadable)?;
        let sizes = miniz_oxide::inflate::decompress_to_vec_with_limit(sizes, 64 << 10).map_err(|_| Fault::Unreadable)?;
        let (mut b, mut at, mut all) = (&sizes[..], long, vec![]);
        for _ in 0..levels.iter().map(|z| 1u32 << (2 * (z - ZONE))).sum() {
            let n = piece::read_varint(&mut b).filter(|n| *n <= MOST).ok_or(Fault::Unreadable)?;
            all.push(at..at + n);
            at += n;
        }
        Ok(Bound(all))
    }

    /// `x` and `y`: of the piece, in its zone.
    fn at(&self, levels: &[u32], z: u32, x: u32, y: u32) -> Range<u64> {
        let before: u32 = levels.iter().take_while(|l| **l < z).map(|l| 1 << (2 * (l - ZONE))).sum();
        self.0[(before + (y << (z - ZONE)) + x) as usize].clone()
    }
}

/// A zone being read: where GitHub said its file is, and its pieces.
#[derive(Default)]
struct Open {
    at: Mutex<Option<(String, Instant)>>,
    bound: Mutex<Option<Arc<Bound>>>,
}

/// Where a zone is read.
struct File<'a> {
    url: String,
    at: u64,
    open: &'a Open,
}

/// The file of each zone, and where the zone begins in it.
type Where = HashMap<(u32, u32), (String, u64)>;

/// A panic elsewhere leaves nothing half done here.
fn held<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The streets, or the buildings, as they are read, in memory only.
pub struct Streets {
    from: String,
    /// The name of the list of their zones, and the zooms of their pieces.
    list: &'static str,
    levels: &'static [u32],
    web: ureq::Agent,
    zones: Mutex<Option<Arc<Where>>>,
    open: Mutex<HashMap<(u32, u32), Arc<Open>>>,
}

impl Streets {
    pub fn new(from: &str) -> Streets {
        Self::of(from, "zones", &LEVELS)
    }

    pub fn buildings(from: &str) -> Streets {
        Self::of(from, "buildings", &BUILT)
    }

    /// The numbers of the houses are in files of their own.
    pub fn addresses(from: &str) -> Streets {
        Self::of(from, "addresses", &DOORS)
    }

    fn of(from: &str, list: &'static str, levels: &'static [u32]) -> Streets {
        let web = ureq::Agent::config_builder()
            // to try streets from this computer
            .https_only(from.starts_with("https://"))
            .timeout_connect(Some(Duration::from_secs(10)))
            .timeout_global(Some(Duration::from_secs(30)))
            .user_agent("Hush")
            .build()
            .into();
        Streets { from: from.into(), list, levels, web, zones: Mutex::default(), open: Mutex::default() }
    }

    /// Nothing of what was looked at stays in memory.
    pub fn forget(&self) {
        *held(&self.zones) = None;
        held(&self.open).clear();
    }

    /// The zones that have streets.
    pub fn covered(&self) -> Result<Vec<(u32, u32)>, Fault> {
        let mut all: Vec<_> = self.zones()?.keys().copied().collect();
        all.sort_unstable();
        Ok(all)
    }

    fn zones(&self) -> Result<Arc<Where>, Fault> {
        let mut kept = held(&self.zones);
        if let Some(z) = &*kept {
            return Ok(z.clone());
        }
        let mut r = self.web.get(format!("{}map-lists/{}.json", self.from, self.list)).call().map_err(|_| Fault::Unreachable)?;
        let b = r.body_mut().with_config().limit(MOST).read_to_vec().map_err(|_| Fault::Unreachable)?;
        let all: Zones = serde_json::from_slice(&b).map_err(|_| Fault::Unreadable)?;
        // a release and a file are words, never another path
        let word = |n: &str| !n.is_empty() && n.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-');
        let named = |n: &str| n.split_once('/').is_some_and(|(release, file)| word(release) && word(file));
        let all: Where = all.zones.into_iter().filter(|(n, _)| named(n)).flat_map(|(n, l)| l.into_iter().map(move |(x, y, at)| ((x, y), (n.clone(), at)))).collect();
        let all = Arc::new(all);
        *kept = Some(all.clone());
        Ok(all)
    }

    /// The pieces from `west` to `east`, those included, at one zoom and one height. None: there is no street there.
    pub fn row(&self, z: u32, y: u32, west: u32, east: u32) -> Result<Vec<Option<Piece>>, Fault> {
        if !self.levels.contains(&z) || y >> z != 0 || east >> z != 0 || west > east || east - west > 64 {
            return Err(Fault::Unreadable);
        }
        let (by, mut all) = (z - ZONE, vec![]);
        for x in west >> by..=east >> by {
            let zone = (x, y >> by);
            let (a, b) = (west.max(x << by), east.min(((x + 1) << by) - 1));
            let ask = || {
                let zones = self.zones()?;
                let Some((name, at)) = zones.get(&zone) else { return Ok((a..=b).map(|_| None).collect()) };
                let open = held(&self.open).entry(zone).or_default().clone();
                let file = File { url: format!("{}{name}.streets", self.from), at: *at, open: &open };
                Ok(self.pieces(&file, z, y - (zone.1 << by), a - (x << by)..b + 1 - (x << by))?.into_iter().map(Some).collect::<Vec<_>>())
            };
            let mut read = ask();
            if read == Err(Fault::Unreadable) {
                // the streets may have been replaced since they were asked about
                held(&self.open).remove(&zone);
                *held(&self.zones) = None;
                read = ask();
            }
            all.extend(read?);
        }
        Ok(all)
    }

    fn pieces(&self, file: &File, z: u32, y: u32, x: Range<u32>) -> Result<Vec<Piece>, Fault> {
        let bound = {
            let mut kept = held(&file.open.bound);
            match &*kept {
                Some(b) => b.clone(),
                None => {
                    let mut start = self.part(file, 0..START)?;
                    let long = Bound::long(&start)?;
                    if long > MOST {
                        return Err(Fault::Unreadable);
                    }
                    if long > start.len() as u64 {
                        start.extend(self.part(file, start.len() as u64..long)?);
                    }
                    kept.insert(Arc::new(Bound::read(&start, self.levels)?)).clone()
                }
            }
        };
        // they follow each other in the file
        let at: Vec<_> = x.map(|x| bound.at(self.levels, z, x, y)).collect();
        let whole = at.first().map_or(0, |r| r.start)..at.last().map_or(0, |r| r.end);
        if whole.end - whole.start > MOST * 4 {
            return Err(Fault::Unreadable);
        }
        let b = if whole.is_empty() { vec![] } else { self.part(file, whole.clone())? };
        at.into_iter()
            .map(|r| match b.get((r.start - whole.start) as usize..(r.end - whole.start) as usize) {
                Some([]) => Ok(Piece::default()),
                Some(b) => Piece::unpack(b).ok_or(Fault::Unreadable),
                None => Err(Fault::Unreachable),
            })
            .collect()
    }

    /// A part of a zone. GitHub answers with another address, which is asked directly from then on.
    fn part(&self, file: &File, r: Range<u64>) -> Result<Vec<u8>, Fault> {
        // as a file says, no further than any could go
        let from = file.at.checked_add(r.start).filter(|n| *n < 1 << 40).ok_or(Fault::Unreadable)?;
        let known = held(&file.open.at).clone().filter(|(_, since)| since.elapsed() < GOOD).map(|(u, _)| u);
        let ask = |u: &str| self.web.get(u).header("Range", format!("bytes={from}-{}", from + (r.end - r.start) - 1)).call();
        // that address may have ended before its time
        let answer = match known.map(|u| ask(&u)) {
            Some(Ok(a)) => a,
            Some(Err(e)) if !matches!(e, ureq::Error::StatusCode(_)) => return Err(Fault::Unreachable),
            _ => {
                let a = ask(&file.url).map_err(|e| match e {
                    ureq::Error::StatusCode(404 | 416) => Fault::Unreadable,
                    _ => Fault::Unreachable,
                })?;
                *held(&file.open.at) = Some((a.get_uri().to_string(), Instant::now()));
                a
            }
        };
        // all of it instead of a part: something between GitHub and here does not know parts
        if answer.status() != 206 {
            return Err(Fault::Unreachable);
        }
        let mut b = vec![];
        answer.into_body().into_reader().take(r.end - r.start).read_to_end(&mut b).map_err(|_| Fault::Unreachable)?;
        Ok(b)
    }
}

/// What the page asks for: « ready », « zones », « row » with its `z`, `y`, `west` and `east`,
/// « buildings » with the same but `z`, « find » with a `street`, the `lat` and `lon` of its city, how far it goes in
/// `km`, the whole `value` it was written in and the name of the `city`, or « forget ». `fold` says how names are compared.
pub fn answer(ask: &serde_json::Value, fold: fn(&str) -> String) -> Result<serde_json::Value, Fault> {
    use serde_json::json;
    let n = |k: &str| ask[k].as_u64().and_then(|n| u32::try_from(n).ok()).ok_or(Fault::Unreadable);
    match (ask["op"].as_str(), ours()) {
        (Some("ready"), s) => Ok(json!(s.is_some())),
        (_, None) => Err(Fault::Unreachable),
        (Some("zones"), Some(s)) => Ok(json!(s.covered()?)),
        // where there are none, or no list of them yet, the streets are seen alone
        (Some("buildings"), Some(_)) => Ok(json!(built().row(14, n("y")?, n("west")?, n("east")?)?)),
        (Some("row"), Some(s)) => Ok(json!(s.row(n("z")?, n("y")?, n("west")?, n("east")?)?)),
        (Some("find"), Some(s)) => {
            let d = |k: &str| ask[k].as_f64().filter(|n| n.is_finite()).ok_or(Fault::Unreadable);
            let street = ask["street"].as_str().filter(|s| s.len() < 400).ok_or(Fault::Unreadable)?;
            let (at, km) = ((d("lat")?, d("lon")?), d("km")?);
            let said = |k: &str| ask[k].as_str().filter(|s| s.len() < 2000).unwrap_or_default();
            // not every country has a list of its doors: the streets of the map, then
            match numbers().door(street, said("value"), said("city"), at, km, fold) {
                Ok(f @ Found::At { .. }) => Ok(json!(f)),
                _ => Ok(json!(s.find(street, at, km, fold)?)),
            }
        }
        (Some("forget"), Some(s)) => {
            s.forget();
            built().forget();
            numbers().forget();
            Ok(json!(null))
        }
        _ => Err(Fault::Unreadable),
    }
}

/// The ones of the project. None: this copy has none.
pub fn ours() -> Option<&'static Streets> {
    static OURS: std::sync::OnceLock<Streets> = std::sync::OnceLock::new();
    (!FROM.is_empty()).then(|| OURS.get_or_init(|| Streets::new(FROM)))
}

fn built() -> &'static Streets {
    static BUILDINGS: std::sync::OnceLock<Streets> = std::sync::OnceLock::new();
    BUILDINGS.get_or_init(|| Streets::buildings(FROM))
}

fn numbers() -> &'static Streets {
    static NUMBERS: std::sync::OnceLock<Streets> = std::sync::OnceLock::new();
    NUMBERS.get_or_init(|| Streets::addresses(FROM))
}

#[cfg(test)]
mod tests;
