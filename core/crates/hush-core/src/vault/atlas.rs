//! What the page « Lieux » draws under the cards: the land, the names of the countries, and those of the cities in sight.
//! It comes with the app (scripts/places.py): nothing is asked of the Internet.

use std::sync::OnceLock;

use serde::Serialize;

use super::places::{column, lands, Names};

/// Whole numbers are in hundredths of a degree, the longitude before the latitude.
#[derive(Debug, Clone, Serialize)]
pub struct Atlas {
    /// Closed outlines: a first point, then what to add for each of the next ones.
    pub rings: &'static [Vec<i32>],
    /// The country each of them is of, by its two letters; empty for a land without a code.
    pub owners: &'static [&'static str],
    /// Points spread evenly over the land, for the globe.
    pub dots: &'static [i32],
    pub countries: Vec<CountryName>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct CountryName {
    pub code: &'static str,
    pub name: &'static str,
    pub lat: f64,
    pub lon: f64,
    /// How many degrees its largest land goes from west to east.
    pub wide: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct CityName {
    pub name: &'static str,
    pub lat: f64,
    pub lon: f64,
    pub people: u32,
}

struct Land {
    rings: Vec<Vec<i32>>,
    owners: Vec<&'static str>,
    dots: Vec<i32>,
    wide: Vec<(&'static str, f64)>,
}

/// Between two rows of dots.
const STEP: i32 = 150;

fn land() -> &'static Land {
    static LAND: OnceLock<Land> = OnceLock::new();
    LAND.get_or_init(|| {
        let raw = miniz_oxide::inflate::decompress_to_vec(include_bytes!("outlines.bin")).expect("outlines.bin");
        let text: &'static str = Box::leak(String::from_utf8(raw).expect("outlines.bin").into_boxed_str());
        let (mut rings, mut owners, mut wide): (Vec<Vec<i32>>, _, _) = (vec![], vec![], vec![]);
        for line in text.lines() {
            let mut c = line.split('\t');
            let mut next = || c.next().unwrap_or("");
            let (code, degrees, all) = (next(), next(), next());
            wide.push((code, degrees.parse().unwrap_or(0.0)));
            rings.extend(all.split(';').map(|r| r.split(' ').filter_map(|n| n.parse().ok()).collect::<Vec<i32>>()));
            owners.resize(rings.len(), code);
        }
        let dots = dots(&rings);
        Land { rings, owners, dots, wide }
    })
}

/// The outlines of a country, in degrees.
pub(super) fn outlines(code: &str) -> Vec<Vec<(f64, f64)>> {
    let l = land();
    let of = l.rings.iter().zip(&l.owners).filter(|(_, o)| **o == code);
    of.map(|(r, _)| points(r).map(|(x, y)| (f64::from(x) / 100.0, f64::from(y) / 100.0)).collect()).collect()
}

/// The points of a ring, one after the other.
fn points(ring: &[i32]) -> impl Iterator<Item = (i32, i32)> + '_ {
    ring.chunks_exact(2).scan((0, 0), |at, step| {
        *at = (at.0 + step[0], at.1 + step[1]);
        Some(*at)
    })
}

fn dots(rings: &[Vec<i32>]) -> Vec<i32> {
    let row = |n: i32| -8400 + n * STEP;
    let count = 2 * 8400 / STEP + 1;
    // where each country meets each row
    let mut met: Vec<Vec<f64>> = vec![vec![]; count as usize];
    for ring in rings {
        let all: Vec<_> = points(ring).collect();
        for (a, b) in all.iter().zip(all.iter().cycle().skip(1)) {
            let (low, high) = if a.1 < b.1 { (a, b) } else { (b, a) };
            // a point on a row counts once
            let first = (low.1 + 8400).div_euclid(STEP) + i32::from((low.1 + 8400).rem_euclid(STEP) != 0);
            for n in first.max(0)..count {
                if row(n) >= high.1 {
                    break;
                }
                met[n as usize].push(low.0 as f64 + (high.0 - low.0) as f64 * (row(n) - low.1) as f64 / (high.1 - low.1) as f64);
            }
        }
    }
    let mut out = vec![];
    for (n, xs) in met.iter_mut().enumerate() {
        xs.sort_by(f64::total_cmp);
        let lat = row(n as i32);
        let around = (240.0 * (lat as f64 / 100.0).to_radians().cos()).round();
        for k in 0..around as i32 {
            let lon = -18000.0 + (k as f64 + if n % 2 == 0 { 0.0 } else { 0.5 }) * 36000.0 / around;
            if xs.partition_point(|x| *x <= lon) % 2 == 1 {
                out.extend([lon.round() as i32, lat]);
            }
        }
    }
    out
}

/// The land and the names of the countries, in this language.
pub fn atlas(lang: &str) -> Atlas {
    let (land, lang) = (land(), column(lang));
    let countries = land.wide.iter().filter_map(|(code, wide)| {
        let c = lands().countries.get(code)?;
        Some(CountryName { code: c.code, name: c.names.shown(lang), lat: c.lat, lon: c.lon, wide: *wide })
    });
    Atlas { rings: &land.rings, owners: &land.owners, dots: &land.dots, countries: countries.collect() }
}

/// The largest cities between two latitudes and two longitudes. `west` may be more than `east`: it goes over the date line.
pub fn cities_in(lang: &str, (south, north): (f64, f64), (west, east): (f64, f64), most: usize) -> Vec<CityName> {
    let lang = column(lang);
    let inside = |lon: f64| if west <= east { (west..=east).contains(&lon) } else { lon >= west || lon <= east };
    let seen = lands().cities.lines().filter_map(|line| {
        let mut c = line.splitn(6, '\t').skip(2);
        let mut number = || c.next().and_then(|n| n.parse::<f64>().ok());
        let (lat, lon) = (number()?, number()?);
        if !(south..=north).contains(&lat) || !inside(lon) {
            return None;
        }
        Some(CityName { lat, lon, people: number()? as u32, name: Names(c.next()?).shown(lang) })
    });
    // they are written the largest first
    seen.take(most).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_land_is_drawn_and_its_countries_named() {
        let a = atlas("fr");
        assert!(a.rings.len() > 1000 && a.rings.iter().all(|r| r.len() >= 8 && r.len() % 2 == 0));
        for ring in a.rings {
            let all: Vec<_> = points(ring).collect();
            assert_eq!(all.first(), all.last());
            assert!(all.iter().all(|p| p.0.abs() <= 18000 && p.1.abs() <= 9000));
        }
        let spain = a.countries.iter().find(|c| c.code == "ES").unwrap();
        assert_eq!(spain.name, "Espagne");
        assert!((8.0..15.0).contains(&spain.wide));
        assert!(a.countries.len() > 230);
        // a dot in the middle of France, none in the middle of the Atlantic
        let near = |lon: i32, lat: i32| a.dots.chunks(2).any(|d| (d[0] - lon).abs() < 200 && (d[1] - lat).abs() < 200);
        assert!(near(250, 4650) && near(13400, -2500) && near(0, -8100));
        assert!(!near(-3500, 3000) && !near(-14000, 0));
    }

    #[test]
    fn the_cities_in_sight_come_the_largest_first() {
        let names = |v: Vec<CityName>| v.into_iter().map(|c| c.name).collect::<Vec<_>>();
        assert_eq!(names(cities_in("fr", (41.0, 51.0), (-5.0, 7.0), 2)), ["Paris", "Barcelone"]);
        assert_eq!(names(cities_in("pt-BR", (38.0, 39.0), (-10.0, -9.0), 1)), ["Lisboa"]);
        // over the date line: Fiji and Samoa
        let pacific = cities_in("en", (-20.0, -10.0), (175.0, -170.0), 100);
        assert!(pacific.iter().any(|c| c.lon > 0.0) && pacific.iter().any(|c| c.lon < 0.0));
        assert!(cities_in("en", (0.0, 1.0), (-30.0, -29.0), 10).is_empty());
    }
}
