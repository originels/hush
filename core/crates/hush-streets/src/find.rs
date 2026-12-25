//! Where a street is, in the city it was written with. The pieces around the middle of the city are read, from the
//! nearest to the farthest, and the names in them are compared here: what was written goes nowhere.

use std::collections::HashSet;

use serde::Serialize;

use super::{Fault, Kind, Piece, Streets};

/// The level whose pieces have every street.
const Z: u32 = 14;
/// Two parts of a name farther than this, in km, are two streets.
pub(crate) const APART: f64 = 0.7;
/// Another street of this name, this many times farther from the middle of the city, is the one of another town.
pub(crate) const FARTHER: f64 = 2.0;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Found {
    /// At the door when there is a number, or on the street, near its middle. The name is the one of the map.
    At {
        lat: f64,
        lon: f64,
        name: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        number: Option<String>,
    },
    /// Several, and nothing says which.
    Many,
    None,
}

impl Found {
    /// `at`: in tiles of the whole world, of which there are `n` from west to east.
    pub(crate) fn on(at: At, n: f64, name: String, number: Option<String>) -> Found {
        Found::At {
            lat: ((std::f64::consts::PI * (1.0 - 2.0 * at.1 / n)).sinh().atan().to_degrees() * 1e6).round() / 1e6,
            lon: ((at.0 / n * 360.0 - 180.0) * 1e6).round() / 1e6,
            name,
            number,
        }
    }
}

/// The middle of a city in tiles of a zoom, how many km wide a tile is there, and how far a point is from that middle.
pub(crate) fn far_from((lat, lon): At, z: u32) -> (At, f64, impl Fn(At) -> f64) {
    let (n, rad) = (f64::from(1u32 << z), lat.to_radians());
    let middle = ((lon + 180.0) / 360.0 * n, (1.0 - rad.tan().asinh() / std::f64::consts::PI) / 2.0 * n);
    let tile = 40_075.0 * rad.cos() / n;
    (middle, tile, move |p: At| (p.0 - middle.0).hypot(p.1 - middle.1) * tile)
}

/// Words that people leave out, or write in another way.
const SMALL: [&str; 22] = ["dom", "de", "du", "des", "d", "la", "le", "les", "l", "of", "the", "da", "do", "dos", "das", "del", "della", "di", "van", "der", "den", "und"];

/// The words for « street » people leave out where the lists have them, as they are compared: « Pikk 20 » is in « Pikk tänav ».
const STREET: [&str; 17] = ["rue", "street", "calle", "rua", "via", "tanav", "ulica", "ulice", "gatve", "iela", "улица", "вулиця", "utca", "strada", "carrer", "carrera", "katu"];

/// The name without its word for « street ». None: it has none, or nothing else.
pub(crate) fn bare(key: &[String]) -> Option<Vec<String>> {
    let rest: Vec<String> = key.iter().filter(|w| !STREET.contains(&w.as_str())).cloned().collect();
    (!rest.is_empty() && rest.len() < key.len()).then_some(rest)
}

/// How a name of a street is compared: its words, whole, without the small ones. `fold` puts it in lower case, without accents.
pub(crate) fn key(name: &str, fold: fn(&str) -> String) -> Vec<String> {
    let folded = fold(name);
    let words: Vec<&str> = folded.split(' ').filter(|w| !w.is_empty()).collect();
    let last = words.len().saturating_sub(1);
    let whole = words.iter().enumerate().map(|(n, w)| match *w {
        "bd" | "bld" | "blvd" | "bvd" | "boul" => "boulevard".to_string(),
        "av" | "ave" | "avda" if n == 0 || n == last => "avenue".into(),
        "avenida" => "avenue".into(),
        "r" if n == 0 => "rue".into(),
        "rua" => "rue".into(),
        // the list of Portugal has nothing but these
        "tv" if n == 0 => "travessa".into(),
        "lg" if n == 0 => "largo".into(),
        "bc" if n == 0 => "beco".into(),
        "cc" if n == 0 => "calcada".into(),
        "pc" if n == 0 => "praca".into(),
        "pct" if n == 0 => "praceta".into(),
        "estr" if n == 0 => "estrada".into(),
        "az" if n == 0 => "azinhaga".into(),
        "al" if n == 0 => "alameda".into(),
        "cpo" if n == 0 => "campo".into(),
        "qta" if n == 0 => "quinta".into(),
        "s" | "sao" | "sta" | "santa" | "sto" | "santo" if n > 0 && n < last => "saint".into(),
        "gen" if n > 0 && n < last => "general".into(),
        "eng" if n > 0 && n < last => "engenheiro".into(),
        "ten" if n > 0 && n < last => "tenente".into(),
        "cor" if n > 0 && n < last => "coronel".into(),
        "cap" if n > 0 && n < last => "capitao".into(),
        "mq" if n > 0 && n < last => "marques".into(),
        "dq" if n > 0 && n < last => "duque".into(),
        "doutor" | "doctor" => "docteur".into(),
        "ch" | "che" if n == 0 => "chemin".into(),
        "pl" if n == 0 => "place".into(),
        "rte" => "route".into(),
        "imp" if n == 0 => "impasse".into(),
        "all" if n == 0 => "allee".into(),
        "allees" => "allee".into(),
        "sq" => "square".into(),
        "fg" | "fbg" => "faubourg".into(),
        "gal" => "general".into(),
        "mal" => "marechal".into(),
        "dr" if n == last => "drive".into(),
        "dr" => "docteur".into(),
        // « Main St »: the same letters as a saint
        "saint" if n == last && n > 0 => "street".into(),
        "rd" => "road".into(),
        "ln" => "lane".into(),
        "nw" => "northwest".into(),
        "ne" if n == last => "northeast".into(),
        "sw" => "southwest".into(),
        "se" if n == last => "southeast".into(),
        "ул" => "улица".into(),
        "ul" => "ulica".into(),
        "tn" => "tanav".into(),
        "pst" => "puiestee".into(),
        "mnt" => "maantee".into(),
        "g" if n == last && n > 0 => "gatve".into(),
        "c" if n == 0 => "calle".into(),
        w if w.ends_with("str") => format!("{w}asse"),
        w => w.into(),
    });
    let all: Vec<String> = whole.collect();
    let kept: Vec<String> = all.iter().filter(|w| !SMALL.contains(&w.as_str())).cloned().collect();
    // the order says little: « улица Ленина », « Ленина улица »
    let mut kept = if kept.is_empty() { all } else { kept };
    kept.sort();
    kept
}

/// What was written, with and without the number of the house, before or after it.
pub(crate) fn street_ways(street: &str, fold: fn(&str) -> String) -> Vec<Vec<String>> {
    let number = |w: &str| w.starts_with(|c: char| c.is_ascii_digit()) && w.chars().filter(|c| c.is_alphabetic()).count() <= 1;
    let words: Vec<&str> = street.split([' ', ',', '\t', '\n']).filter(|w| !w.is_empty()).collect();
    let after = words.iter().position(|w| !number(w) && !matches!(w.to_lowercase().as_str(), "bis" | "ter" | "quater" | "n°" | "№" | "-")).unwrap_or(0);
    let before = words.iter().rposition(|w| !number(w)).map_or(words.len(), |n| n + 1).max(after);
    let mut all: Vec<Vec<String>> = vec![];
    for w in [&words[after..], &words[after..before], &words[..], &words[..before]] {
        let k = key(&w.join(" "), fold);
        if !k.is_empty() && !all.contains(&k) {
            all.push(k);
        }
    }
    all
}

/// The number of the house in what was written, before the street or after it: « 12 bis », then « 12 ».
pub(crate) fn house(street: &str) -> Vec<String> {
    let words: Vec<&str> = street.split([' ', ',', '\t', '\n']).filter(|w| !w.is_empty()).collect();
    let number = |w: &str| w.starts_with(|c: char| c.is_ascii_digit()) && w.chars().filter(|c| c.is_alphabetic() && !matches!(c, 'b' | 'i' | 's' | 't' | 'e' | 'r')).count() <= 1 && w.len() < 12;
    let more = |w: &str| matches!(w.to_lowercase().as_str(), "bis" | "ter" | "quater") || w.len() == 1 && w.chars().all(char::is_alphabetic);
    let mut all = vec![];
    let ends = [words.iter().position(|w| number(w)).filter(|n| *n < 2), words.iter().rposition(|w| number(w)).filter(|n| n + 2 >= words.len())];
    for n in ends.into_iter().flatten() {
        if let Some(m) = words.get(n + 1).filter(|w| more(w)) {
            all.push(format!("{} {m}", words[n]));
        } else {
            all.push(words[n].to_string());
        }
    }
    all.dedup();
    all
}

pub(crate) type At = (f64, f64);

/// The parts of a street, each a line in tiles of the whole world.
struct Part {
    way: usize,
    name: String,
    points: Vec<At>,
}

impl Streets {
    /// Looks for a street no farther than `km` from the middle of its city.
    pub fn find(&self, street: &str, (lat, lon): At, km: f64, fold: fn(&str) -> String) -> Result<Found, Fault> {
        let ways = street_ways(street, fold);
        if ways.is_empty() || !(lat.abs() < 85.0 && lon.abs() <= 180.0) {
            return Ok(Found::None);
        }
        let (middle, tile, far) = far_from((lat, lon), Z);
        let km = km.clamp(1.0, 14.0);
        let most = ((km / tile).ceil() as i64).min(12);
        let (x, y) = (middle.0 as i64, middle.1 as i64);
        let mut parts: Vec<Part> = vec![];
        let mut done = -1;
        for ring in [1, most.div_euclid(2), most] {
            if ring <= done {
                continue;
            }
            // each row of the square, without what was read before
            let rows = (y - ring..=y + ring).flat_map(|row| {
                let whole = [(row, x - ring, x + ring)].into_iter().filter(|_| (row - y).abs() > done).collect::<Vec<_>>();
                if whole.is_empty() { vec![(row, x - ring, x - done - 1), (row, x + done + 1, x + ring)] } else { whole }
            });
            let last = (1 << Z) - 1;
            let rows: Vec<_> = rows.map(|(row, a, b)| (row, a.max(0), b.min(last))).filter(|(row, a, b)| (0..=last).contains(row) && a <= b).collect();
            // a few at a time
            for some in rows.chunks(6) {
                let read = std::thread::scope(|s| {
                    let asked: Vec<_> = some.iter().map(|&(row, a, b)| s.spawn(move || self.row(Z, row as u32, a as u32, b as u32).map(|p| (row, a, p)))).collect();
                    asked.into_iter().map(|t| t.join().unwrap_or(Err(Fault::Unreadable))).collect::<Result<Vec<_>, _>>()
                })?;
                for (row, a, pieces) in read {
                    for (n, p) in pieces.into_iter().enumerate() {
                        gather(p, (a + n as i64) as f64, row as f64, &ways, fold, &mut parts);
                    }
                }
            }
            done = ring;
            let found = choose(&parts, tile, &far, km);
            if found != Found::None {
                return Ok(found);
            }
        }
        Ok(Found::None)
    }
}

/// The parts of a piece that go by one of these names.
fn gather(p: Option<Piece>, x: f64, y: f64, ways: &[Vec<String>], fold: fn(&str) -> String, parts: &mut Vec<Part>) {
    let (mut no, mut yes): (HashSet<String>, Vec<(String, usize)>) = Default::default();
    for l in p.into_iter().flat_map(|p| p.lines) {
        if l.name.is_empty() || !(Kind::Path..=Kind::Highway).contains(&l.kind) || l.kind == Kind::Rail || no.contains(&l.name) {
            continue;
        }
        let way = yes.iter().find(|(n, _)| *n == l.name).map(|(_, w)| *w).or_else(|| {
            let k = key(&l.name, fold);
            ways.iter().position(|w| *w == k)
        });
        let Some(way) = way else {
            no.insert(l.name);
            continue;
        };
        yes.push((l.name.clone(), way));
        let points = l.points.iter().map(|p| (x + f64::from(p.0) / 4096.0, y + f64::from(p.1) / 4096.0)).collect();
        parts.push(Part { way, name: l.name, points });
    }
}

/// The street among these parts: those that are near each other are one.
fn choose(parts: &[Part], tile: f64, far: &dyn Fn(At) -> f64, km: f64) -> Found {
    let Some(way) = parts.iter().map(|p| p.way).min() else { return Found::None };
    let mut streets: Vec<Vec<&Part>> = vec![];
    for p in parts.iter().filter(|p| p.way == way && !p.points.is_empty()) {
        let near = |o: &Part| o.points.iter().any(|a| p.points.iter().any(|b| (a.0 - b.0).hypot(a.1 - b.1) * tile <= APART));
        let (with, mut rest): (Vec<_>, Vec<_>) = streets.into_iter().partition(|s| s.iter().any(|o| near(o)));
        let mut one: Vec<&Part> = with.into_iter().flatten().collect();
        one.push(p);
        rest.push(one);
        streets = rest;
    }
    let mut all: Vec<(f64, At, &str)> = streets.iter().map(|s| (on(s), s)).map(|(at, s)| (far(at), at, s[0].name.as_str())).filter(|s| s.0 <= km * 1.1).collect();
    all.sort_by(|a, b| a.0.total_cmp(&b.0));
    match all.as_slice() {
        [] => Found::None,
        [first, second, ..] if second.0 < first.0 * FARTHER => Found::Many,
        [(_, at, name), ..] => Found::on(*at, f64::from(1u32 << Z), (*name).to_string(), None),
    }
}

/// The point of a street that is the nearest to its middle.
fn on(street: &[&Part]) -> At {
    let (mut sum, mut long) = ((0.0, 0.0), 0.0);
    let sides = || street.iter().flat_map(|p| p.points.windows(2)).map(|w| (w[0], w[1]));
    for (a, b) in sides() {
        let l = (b.0 - a.0).hypot(b.1 - a.1);
        sum = (sum.0 + (a.0 + b.0) / 2.0 * l, sum.1 + (a.1 + b.1) / 2.0 * l);
        long += l;
    }
    if long == 0.0 {
        return street[0].points[0];
    }
    let m = (sum.0 / long, sum.1 / long);
    let nearest = sides().map(|(a, b)| {
        let (dx, dy) = (b.0 - a.0, b.1 - a.1);
        let t = (((m.0 - a.0) * dx + (m.1 - a.1) * dy) / (dx * dx + dy * dy).max(f64::MIN_POSITIVE)).clamp(0.0, 1.0);
        (a.0 + t * dx, a.1 + t * dy)
    });
    nearest.min_by(|a, b| (a.0 - m.0).hypot(a.1 - m.1).total_cmp(&(b.0 - m.0).hypot(b.1 - m.1))).unwrap_or(m)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn low(s: &str) -> String {
        s.to_lowercase().replace(['é', 'è'], "e").replace('ã', "a").replace('ç', "c").replace('ß', "ss").replace(['\'', '-', '.', '’'], " ").split_whitespace().map(|w| if w == "st" { "saint" } else { w }).collect::<Vec<_>>().join(" ")
    }

    #[test]
    fn names_as_people_write_them() {
        for (written, map) in [
            ("12 rue des Lilas", "Rue des Lilas"), ("12 bis, rue des lilas", "Rue des Lilas"), ("12B rue lilas", "Rue des Lilas"), ("4 bd de la République", "Boulevard de la République"),
            ("7 av. Foch", "Avenue Foch"), ("3 rue du 8 mai 1945", "Rue du 8 Mai 1945"), ("Unter den Linden 77", "Unter den Linden"), ("Hauptstr. 4", "Hauptstraße"), ("4 Main St", "Main Street"),
            ("Avenida da Liberdade 110", "Avenida da Liberdade"), ("1 place St-Pierre", "Place Saint-Pierre"), ("5 rue de l'Église", "Rue de l’Église"),
            ("Rua da Conceição 45", "R CONCEIÇÃO"), ("Rua de São Julião 72", "R S JULIÃO"), ("Travessa Dom Vasco 3", "TV D VASCO"), ("Praça do Comércio 1", "PC COMÉRCIO"), ("Rua Doutor Rodrigo de Sousa 2", "R DR RODRIGO DE SOUSA"),
        ] {
            assert!(street_ways(written, low).contains(&key(map, low)), "{written}: {:?} {:?}", street_ways(written, low), key(map, low));
        }
        for (written, map) in [("12 rue des Lilas", "Avenue des Lilas"), ("12 rue des Lilas", "Rue des Lilas Blancs"), ("8 rue du 8 mai 1945", "Rue du 11 Novembre")] {
            assert!(!street_ways(written, low).contains(&key(map, low)), "{written}");
        }
    }

    #[test]
    fn the_word_for_street_can_be_left_out() {
        for (written, list) in [("Pikk 20", "Pikk tänav"), ("Nowy Świat 5", "ulica Nowy Świat"), ("Gedimino 9", "Gedimino gatvė"), ("Mayor 10", "Calle Mayor")] {
            let name = |s: &str| low(s).replace('ä', "a").replace('ė', "e");
            assert!(street_ways(written, name).iter().any(|w| bare(&key(list, name)).as_ref() == Some(w)), "{written}");
        }
        assert_eq!(bare(&key("Rue", low)), None);
        assert_eq!(bare(&key("Avenue Foch", low)), None);
    }

    #[test]
    fn one_street_or_several() {
        let part = |x: f64, y: f64| Part { way: 0, name: "Rue".into(), points: vec![(x, y), (x + 0.1, y)] };
        // the middle of the city is at 100, 100, and a tile is 1 km wide
        let far = |p: At| (p.0 - 100.0).hypot(p.1 - 100.0);
        let told = |parts: &[Part]| choose(parts, 1.0, &far, 5.0);
        assert_eq!(told(&[]), Found::None);
        assert!(matches!(told(&[part(101.0, 100.0), part(101.3, 100.0)]), Found::At { .. }));
        assert_eq!(told(&[part(101.0, 100.0), part(98.5, 100.0)]), Found::Many);
        assert!(matches!(told(&[part(101.0, 100.0), part(104.0, 100.0)]), Found::At { .. }));
        assert_eq!(told(&[part(108.0, 100.0)]), Found::None);
        // on the street, even if it turns
        let turned = Part { way: 0, name: "Rue".into(), points: vec![(100.0, 100.0), (101.0, 100.0), (101.0, 101.0)] };
        let at = on(&[&turned]);
        assert!(at.1 == 100.0 || at.0 == 101.0, "{at:?}");
    }
}
