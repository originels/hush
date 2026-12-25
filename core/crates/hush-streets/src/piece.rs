//! A piece of the map: what is drawn of it, and the names written on it, in 4096ths of its side.

use serde::Serialize;

/// In the order they are drawn: a street over a railway, a highway over a street.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[repr(u8)]
#[serde(into = "u8")]
pub enum Kind {
    /// Areas.
    Water,
    Green,
    /// Lines.
    Border,
    River,
    Path,
    Rail,
    Minor,
    Medium,
    Major,
    Highway,
    /// Names of places: a village or a district, then smaller ones.
    Village,
    Hamlet,
}

impl From<Kind> for u8 {
    fn from(k: Kind) -> u8 {
        k as u8
    }
}

impl Kind {
    const ALL: [Kind; 12] = [Kind::Water, Kind::Green, Kind::Border, Kind::River, Kind::Path, Kind::Rail, Kind::Minor, Kind::Medium, Kind::Major, Kind::Highway, Kind::Village, Kind::Hamlet];
}

#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub kind: Kind,
    /// Empty when it has none.
    pub name: String,
    /// An area does not say its first point again.
    pub points: Vec<(i32, i32)>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Place {
    pub kind: Kind,
    pub name: String,
    pub x: i32,
    pub y: i32,
}

/// The name of a street, on its longest straight part.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Label {
    pub kind: Kind,
    pub name: String,
    /// The middle of that part, its angle (never upside down) and its length.
    pub x: f32,
    pub y: f32,
    pub angle: f32,
    pub long: f32,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Piece {
    pub lines: Vec<Line>,
    pub places: Vec<Place>,
}

/// What the apps draw: the lines of a kind together, each as its first point then the steps between them.
#[derive(Serialize)]
struct Drawn<'a> {
    lines: Vec<(Kind, Vec<Vec<i32>>)>,
    labels: Vec<Label>,
    places: &'a [Place],
}

impl Serialize for Piece {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let mut lines: Vec<(Kind, Vec<Vec<i32>>)> = vec![];
        for kind in Kind::ALL {
            let steps = |l: &Line| {
                let (mut x, mut y) = (0, 0);
                l.points.iter().flat_map(|p| [p.0 - std::mem::replace(&mut x, p.0), p.1 - std::mem::replace(&mut y, p.1)]).collect()
            };
            let all: Vec<_> = self.lines.iter().filter(|l| l.kind == kind).map(steps).collect();
            if !all.is_empty() {
                lines.push((kind, all));
            }
        }
        Drawn { lines, labels: self.labels(), places: &self.places }.serialize(s)
    }
}

pub(crate) fn varint(b: &mut Vec<u8>, mut n: u64) {
    while n > 127 {
        b.push(n as u8 | 128);
        n >>= 7;
    }
    b.push(n as u8);
}

pub(crate) fn read_varint(b: &mut &[u8]) -> Option<u64> {
    let mut n = 0;
    for by in (0..63).step_by(7) {
        let (&c, rest) = b.split_first()?;
        *b = rest;
        n |= u64::from(c & 127) << by;
        if c < 128 {
            return Some(n);
        }
    }
    None
}

fn signed(b: &mut Vec<u8>, n: i32) {
    varint(b, u64::from(((n << 1) ^ (n >> 31)) as u32));
}

fn read_signed(b: &mut &[u8]) -> Option<i32> {
    let n = u32::try_from(read_varint(b)?).ok()?;
    Some((n >> 1) as i32 ^ -((n & 1) as i32))
}

impl Piece {
    pub fn is_empty(&self) -> bool {
        self.lines.is_empty() && self.places.is_empty()
    }

    pub fn pack(&self) -> Vec<u8> {
        let mut names: Vec<&str> = self.lines.iter().map(|l| &l.name[..]).chain(self.places.iter().map(|p| &p.name[..])).filter(|n| !n.is_empty()).collect();
        names.sort_unstable();
        names.dedup();
        let named = |n: &str| names.binary_search(&n).map_or(0, |k| k as u64 + 1);
        let mut b = vec![];
        varint(&mut b, names.len() as u64);
        for n in &names {
            varint(&mut b, n.len() as u64);
            b.extend(n.as_bytes());
        }
        varint(&mut b, self.lines.len() as u64);
        for l in &self.lines {
            b.push(l.kind.into());
            varint(&mut b, named(&l.name));
            varint(&mut b, l.points.len() as u64);
            let (mut x, mut y) = (0, 0);
            for p in &l.points {
                signed(&mut b, p.0 - x);
                signed(&mut b, p.1 - y);
                (x, y) = *p;
            }
        }
        varint(&mut b, self.places.len() as u64);
        for p in &self.places {
            b.push(p.kind.into());
            varint(&mut b, named(&p.name));
            signed(&mut b, p.x);
            signed(&mut b, p.y);
        }
        miniz_oxide::deflate::compress_to_vec(&b, 10)
    }

    /// None: it is not one.
    pub fn unpack(packed: &[u8]) -> Option<Piece> {
        let raw = miniz_oxide::inflate::decompress_to_vec_with_limit(packed, 32 << 20).ok()?;
        let b = &mut &raw[..];
        let names = (0..read_varint(b)?)
            .map(|_| {
                let long = usize::try_from(read_varint(b)?).ok()?;
                let (n, rest) = b.split_at_checked(long)?;
                *b = rest;
                Some(std::str::from_utf8(n).ok()?.to_string())
            })
            .collect::<Option<Vec<_>>>()?;
        let named = |b: &mut &[u8]| match read_varint(b)? {
            0 => Some(String::new()),
            n => names.get(usize::try_from(n).ok()? - 1).cloned(),
        };
        let kind = |b: &mut &[u8]| {
            let (&k, rest) = b.split_first()?;
            *b = rest;
            Kind::ALL.get(usize::from(k)).copied()
        };
        let lines = (0..read_varint(b)?)
            .map(|_| {
                let (kind, name, mut x, mut y) = (kind(b)?, named(b)?, 0i32, 0i32);
                let points = (0..read_varint(b)?)
                    .map(|_| {
                        x = x.checked_add(read_signed(b)?)?;
                        y = y.checked_add(read_signed(b)?)?;
                        // no piece draws far out of itself
                        (x.abs() < 1 << 16 && y.abs() < 1 << 16).then_some((x, y))
                    })
                    .collect::<Option<_>>()?;
                Some(Line { kind, name, points })
            })
            .collect::<Option<_>>()?;
        let places = (0..read_varint(b)?).map(|_| Some(Place { kind: kind(b)?, name: named(b)?, x: read_signed(b)?, y: read_signed(b)? })).collect::<Option<_>>()?;
        b.is_empty().then_some(Piece { lines, places })
    }

    /// The longest first.
    pub fn labels(&self) -> Vec<Label> {
        let mut all: Vec<_> = self.lines.iter().filter(|l| !l.name.is_empty() && l.kind >= Kind::Border && l.kind < Kind::Village).filter_map(label).collect();
        all.sort_by(|a, b| b.kind.cmp(&a.kind).then(b.long.total_cmp(&a.long)));
        all
    }
}

fn label(l: &Line) -> Option<Label> {
    let p: Vec<(f32, f32)> = l.points.iter().map(|p| (p.0 as f32, p.1 as f32)).collect();
    let (mut from, mut best) = (0, (0.0, 0, 0));
    for k in 1..p.len() {
        // back to where this end is seen in a line: nothing of it farther from the chord than a letter is high
        while from + 1 < k {
            let (a, b) = (p[from], p[k]);
            let (x, y) = (b.0 - a.0, b.1 - a.1);
            let long = x.hypot(y).max(1.0);
            let off = p[from..k].iter().map(|c| ((c.0 - a.0) * y - (c.1 - a.1) * x).abs() / long).fold(0.0, f32::max);
            if off < (long * 0.04).max(6.0) {
                break;
            }
            from += 1;
        }
        let long = (p[k].0 - p[from].0).hypot(p[k].1 - p[from].1);
        if long > best.0 {
            best = (long, from, k);
        }
    }
    let (long, a, b) = (best.0, p.get(best.1)?, p.get(best.2)?);
    let (x, y) = ((a.0 + b.0) / 2.0, (a.1 + b.1) / 2.0);
    // its middle belongs to the next piece, which has it too
    if long < 60.0 || !(0.0..4096.0).contains(&x) || !(0.0..4096.0).contains(&y) {
        return None;
    }
    let (dx, dy) = if b.0 < a.0 || (b.0 == a.0 && b.1 < a.1) { (a.0 - b.0, a.1 - b.1) } else { (b.0 - a.0, b.1 - a.1) };
    Some(Label { kind: l.kind, name: l.name.clone(), x, y, angle: (dy.atan2(dx) * 1000.0).round() / 1000.0, long: long.round() })
}
