//! Where the cards of a project are, read in their details without Internet: « Lyon », « 12 rue X, 69001 Lyon »,
//! « 45.76, 4.84 », or only a country. What could be two places, or none, is told as it is, never guessed.
//! The names come from places.bin, written by scripts/places.py.

use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;

use serde::Serialize;
use uuid::Uuid;

use super::timeline::base;
use super::Vault;
use crate::error::Result;
use crate::model::{Item, ItemKind};

/// How much is known of a place.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Precision {
    /// Coordinates.
    Exact,
    City,
    /// The point is only where the name of the country is best written.
    Country,
}

/// A city a value could be. The label, written in its stead, is understood.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Choice {
    pub label: String,
    pub lat: f64,
    pub lon: f64,
}

/// What keeps a detail from saying where it is, or from saying it better.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Trouble {
    /// The point is the one of the city: Hush does not know where the street is.
    Street,
    /// A street, or a name, without a city.
    CityMissing,
    CityUnknown,
    /// There is such a city, but not in the country that is written.
    CityElsewhere,
    CityMany,
    CountryUnknown,
    CountryMany,
    Coordinates,
}

/// A place of a card. Without a precision, it was not understood, or could be one of `choices`.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Spot {
    pub item: Uuid,
    /// The detail it is in. None: the title of the card.
    pub field: Option<String>,
    /// As it was written.
    pub value: String,
    pub precision: Option<Precision>,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub city: Option<String>,
    /// Its two letters.
    pub country: Option<String>,
    pub country_name: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub choices: Vec<Choice>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub trouble: Option<Trouble>,
    /// The words it comes from, as they were written.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub part: Option<String>,
    /// With a street to look for: how far from the middle of the city it may be, in km. A guess, from how many live there.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub around: Option<f64>,
}

/// The columns of names in places.bin, after the usual one.
const LANGS: [&str; 10] = ["ar", "de", "en", "es", "fa", "fr", "pt", "ru", "tr", "zh"];
/// A city this many times larger than the next one of the same name is the one people mean.
const LARGER: u32 = 5;
const MOST_CHOICES: usize = 12;
/// The two letters of the provinces of Canada, which GeoNames numbers.
const CANADA: [(&str, &str); 13] = [
    ("AB", "01"), ("BC", "02"), ("MB", "03"), ("NB", "04"), ("NL", "05"), ("NS", "07"), ("ON", "08"), ("PE", "09"), ("QC", "10"), ("SK", "11"), ("YT", "12"),
    ("NT", "13"), ("NU", "14"),
];

// ── The names ──

pub(super) struct Country {
    pub(super) code: &'static str,
    pub(super) lat: f64,
    pub(super) lon: f64,
    pub(super) names: Names,
}

/// The usual name, then one column for each language.
#[derive(Clone, Copy)]
pub(super) struct Names(pub(super) &'static str);

impl Names {
    fn all(self) -> impl Iterator<Item = &'static str> {
        self.0.split(['\t', '|']).filter(|n| !n.is_empty())
    }
    pub(super) fn shown(self, lang: usize) -> &'static str {
        let first = |c: &'static str| c.split('|').next().unwrap_or(c);
        let mut columns = self.0.split('\t');
        let usual = first(columns.next().unwrap_or(""));
        columns.nth(lang).map(first).filter(|n| !n.is_empty()).unwrap_or(usual)
    }
}

pub(super) type Region = (&'static str, &'static str);

pub(super) struct Lands {
    pub(super) countries: HashMap<&'static str, Country>,
    pub(super) regions: HashMap<Region, Names>,
    country_named: HashMap<String, Vec<&'static str>>,
    region_named: HashMap<String, Vec<Region>>,
    /// The lines of the cities, the largest first.
    pub(super) cities: &'static str,
}

#[derive(Clone, Copy)]
struct City {
    country: &'static str,
    region: &'static str,
    lat: f64,
    lon: f64,
    people: u32,
    names: Names,
}

pub(super) fn lands() -> &'static Lands {
    static LANDS: OnceLock<Lands> = OnceLock::new();
    LANDS.get_or_init(|| {
        let raw = miniz_oxide::inflate::decompress_to_vec(include_bytes!("places.bin")).expect("places.bin");
        let mut rest: &'static str = Box::leak(String::from_utf8(raw).expect("places.bin").into_boxed_str());
        let mut l = Lands { countries: HashMap::new(), regions: HashMap::new(), country_named: HashMap::new(), region_named: HashMap::new(), cities: "" };
        while let Some((line, after)) = rest.split_once('\n') {
            if let Some(line) = line.strip_prefix("C\t") {
                let mut c = line.splitn(5, '\t');
                let mut next = || c.next().unwrap_or("");
                let (code, three, lat, lon, names) = (next(), next(), next(), next(), Names(next()));
                for n in names.all().chain([three]).map(fold).collect::<HashSet<_>>() {
                    l.country_named.entry(n).or_default().push(code);
                }
                l.countries.insert(code, Country { code, lat: lat.parse().unwrap_or(0.0), lon: lon.parse().unwrap_or(0.0), names });
            } else if let Some(line) = line.strip_prefix("R\t") {
                let mut c = line.splitn(3, '\t');
                let mut next = || c.next().unwrap_or("");
                let (region, names) = ((next(), next()), Names(next()));
                for n in names.all().map(fold).collect::<HashSet<_>>() {
                    l.region_named.entry(n).or_default().push(region);
                }
                l.regions.insert(region, names);
            } else {
                break;
            }
            rest = after;
        }
        l.cities = rest;
        l
    })
}

/// The cities that go by one of these names, the largest first.
fn cities(wanted: &HashSet<String>) -> HashMap<String, Vec<City>> {
    let mut found: HashMap<String, Vec<City>> = HashMap::new();
    if wanted.is_empty() {
        return found;
    }
    for line in lands().cities.lines() {
        let mut c = line.splitn(6, '\t');
        let mut next = || c.next().unwrap_or("");
        let (country, region, lat, lon, people, names) = (next(), next(), next(), next(), next(), Names(next()));
        let mut city = None;
        for key in names.all().map(fold).filter(|k| wanted.contains(k)) {
            let city = *city.get_or_insert_with(|| City {
                country,
                region,
                lat: lat.parse().unwrap_or(0.0),
                lon: lon.parse().unwrap_or(0.0),
                people: people.parse().unwrap_or(0),
                names,
            });
            let list = found.entry(key).or_default();
            // a smaller one of the same region could not be told from it
            if !list.iter().any(|o| (o.country, o.region) == (country, region)) {
                list.push(city);
            }
        }
    }
    found
}

/// A name as it is compared: in lower case, without accents nor signs, one space between two words.
pub fn fold(name: &str) -> String {
    let mut out = String::with_capacity(name.len());
    for c in name.chars().flat_map(char::to_lowercase) {
        let c = match c {
            'a'..='z' | '0'..='9' => c,
            // accents on their own, tatweel, vowels of Arabic, joiners and marks of direction
            '\u{300}'..='\u{36f}' | '\u{640}' | '\u{64b}'..='\u{65f}' | '\u{670}' | '\u{200b}'..='\u{200f}' | '\'' | '’' | 'ʼ' | 'ʻ' | '‘' | '`' | 'ʿ' | 'ʾ' => {
                // « L'Aquila », « L Aquila »
                if matches!(c, '\'' | '’' | '‘') { ' ' } else { continue }
            }
            'à'..='å' | 'ā' | 'ă' | 'ą' | 'ǎ' | 'ả' | 'ạ' | 'ấ'..='ặ' => 'a',
            'ç' | 'ć' | 'č' | 'ċ' | 'ĉ' => 'c',
            'ď' | 'đ' | 'ḑ' | 'ḍ' | 'ð' => 'd',
            'è'..='ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' | 'ẹ'..='ệ' | 'ə' => 'e',
            'ğ' | 'ģ' | 'ġ' | 'ĝ' => 'g',
            'ħ' | 'ḩ' | 'ḥ' | 'ĥ' => 'h',
            'ì'..='ï' | 'ĩ' | 'ī' | 'ĭ' | 'į' | 'ı' | 'ỉ' | 'ị' => 'i',
            'ķ' | 'ḵ' => 'k',
            'ł' | 'ļ' | 'ľ' | 'ĺ' => 'l',
            'ñ' | 'ń' | 'ņ' | 'ň' => 'n',
            'ò'..='ö' | 'ø' | 'ō' | 'ŏ' | 'ő' | 'ơ' | 'ọ'..='ợ' => 'o',
            'ŕ' | 'ř' | 'ŗ' => 'r',
            'ś' | 'ş' | 'š' | 'ș' | 'ŝ' | 'ṣ' => 's',
            'ť' | 'ţ' | 'ț' | 'ŧ' | 'ṭ' => 't',
            'ù'..='ü' | 'ũ' | 'ū' | 'ŭ' | 'ů' | 'ű' | 'ų' | 'ư' | 'ụ'..='ự' => 'u',
            'ý' | 'ÿ' | 'ỳ'..='ỹ' => 'y',
            'ź' | 'ż' | 'ž' | 'ẓ' => 'z',
            'ß' => {
                out.push('s');
                's'
            }
            'æ' => {
                out.push('a');
                'e'
            }
            'œ' => {
                out.push('o');
                'e'
            }
            'ё' => 'е',
            // the same letters of Arabic and of Persian
            'أ' | 'إ' | 'آ' | 'ٱ' => 'ا',
            'ي' | 'ى' | 'ئ' => 'ی',
            'ك' => 'ک',
            'ة' | 'ۀ' => 'ه',
            c if c.is_alphanumeric() => c,
            _ => ' ',
        };
        if c != ' ' || !out.is_empty() && !out.ends_with(' ') {
            out.push(c);
        }
    }
    let out = out.trim_end();
    if out.split(' ').any(|w| matches!(w, "st" | "ste")) {
        return out.split(' ').map(|w| match w { "st" => "saint", "ste" => "sainte", w => w }).collect::<Vec<_>>().join(" ");
    }
    out.to_string()
}

// ── What is written ──

/// « 48.85, 2.35 », « 48,85 ; 2,35 », « 48°51'24"N 2°21'03"E », « geo:48.85,2.35 » or the address of a map.
fn coordinates(value: &str) -> Option<(f64, f64)> {
    let value = value.trim();
    if value.chars().count() > 400 {
        return None;
    }
    if let Some((_, link)) = value.split_once("://") {
        // « …/@48.85,2.35,17z », « …?q=48.85,2.35 », « …#map=17/48.85/2.35 »
        return ["/@", "?q=", "&q=", "query=", "?ll=", "&ll=", "#map="].iter().find_map(|mark| {
            let after = link.split_once(mark)?.1;
            let after = if *mark == "#map=" { after.split_once('/')?.1 } else { after };
            let mut n = after.split([',', '/', '&', '?', '#']).flat_map(|p| p.split("%2C"));
            on_earth(plain(n.next()?)?, plain(n.next()?)?)
        });
    }
    let value = value.strip_prefix("geo:").map_or(value, |v| v.split([';', '?']).next().unwrap_or(v)).replace(['−', '–'], "-");
    let value = value.trim_matches(['(', ')', '[', ']', ' ']);
    if value.contains(['°', 'º']) || value.starts_with(|c| "NSEWOnsewo".contains(c)) || value.ends_with(|c| "NSEWOnsewo".contains(c)) {
        return with_sides(value);
    }
    let words = |cut: &[char]| value.split(cut).map(str::trim).filter(|w| !w.is_empty()).map(str::to_string).collect::<Vec<_>>();
    // a comma between the two, or in each of them
    for pair in [words(&[',']), words(&[';', '/']), words(&[' ', '\t', '\n'])] {
        if let [a, b] = pair.as_slice() {
            // « 48, 2 » may count anything
            let (a, b) = (a.trim_end_matches(',').replace(',', "."), b.replace(',', "."));
            if a.contains('.') && b.contains('.') {
                return on_earth(plain(&a)?, plain(&b)?);
            }
        }
    }
    // « 48,85, 2,35 »
    match value.split(", ").collect::<Vec<_>>().as_slice() {
        [a, b] if a.contains(',') && b.contains(',') => on_earth(plain(&a.replace(',', "."))?, plain(&b.replace(',', "."))?),
        _ => None,
    }
}

fn plain(n: &str) -> Option<f64> {
    let n = n.trim();
    (!n.is_empty() && n.chars().all(|c| c.is_ascii_digit() || "+-.".contains(c))).then(|| n.parse().ok()).flatten()
}

fn on_earth(lat: f64, lon: f64) -> Option<(f64, f64)> {
    // 0, 0 is what tools write when they do not know
    (lat.abs() <= 90.0 && lon.abs() <= 180.0 && (lat, lon) != (0.0, 0.0)).then_some((lat, lon))
}

/// Degrees, with minutes and seconds or not, and the letter of their side.
fn with_sides(value: &str) -> Option<(f64, f64)> {
    let (mut found, mut parts, mut number, mut before) = (vec![], vec![], String::new(), None);
    let close = |parts: &mut Vec<f64>, side: char| -> Option<(bool, f64)> {
        let valid = (1..=3).contains(&parts.len()) && parts.iter().skip(1).all(|p| (0.0..60.0).contains(p)) && (parts.len() == 1 || parts[0] >= 0.0);
        let n = parts.iter().rev().fold(0.0, |n, p| n / 60.0 + p);
        parts.clear();
        valid.then_some((matches!(side, 'N' | 'S'), if matches!(side, 'S' | 'W' | 'O') { -n } else { n }))
    };
    for c in value.chars().chain([' ']) {
        if c.is_ascii_digit() || c == '.' || c == '-' && number.is_empty() || c == ',' && !number.is_empty() && !number.contains('.') {
            number.push(if c == ',' { '.' } else { c });
            continue;
        }
        if !number.is_empty() {
            parts.push(number.trim_end_matches('.').parse().ok()?);
            number.clear();
        }
        match c.to_ascii_uppercase() {
            side @ ('N' | 'S' | 'E' | 'W' | 'O') => match (parts.is_empty(), before) {
                // the letter comes first: « N 48.85 E 2.35 »
                (true, None) => before = Some(side),
                (false, Some(b)) => {
                    found.push(close(&mut parts, b)?);
                    before = Some(side);
                }
                (false, None) => found.push(close(&mut parts, side)?),
                _ => return None,
            },
            '°' | 'º' | '\'' | '’' | '′' | '"' | '”' | '″' | ' ' | ',' | ';' => {}
            _ => return None,
        }
    }
    if let (Some(b), false) = (before, parts.is_empty()) {
        found.push(close(&mut parts, b)?);
    }
    match (found.as_slice(), parts.is_empty()) {
        ([(true, lat), (false, lon)] | [(false, lon), (true, lat)], true) => on_earth(*lat, *lon),
        _ => None,
    }
}

/// One way to read a part of what is written: the name of a city, and what was with it.
struct Way {
    part: usize,
    name: String,
    /// « Lyon France »: the country written after it.
    after: Option<String>,
}

/// What is written, cut where a person would.
struct Text {
    /// Each as written, to know « IL » from « il », and the one it is a piece of.
    parts: Vec<(String, Option<usize>)>,
    ways: Vec<Way>,
}

fn cut(value: &str) -> Text {
    let mut parts: Vec<(String, Option<usize>)> = vec![];
    let mut add = |p: &str, of: Option<usize>| {
        let p = p.trim();
        if !p.is_empty() && !parts.iter().any(|o| o.0 == p) && parts.len() < 24 {
            parts.push((p.to_string(), of));
        }
        parts.len() - 1
    };
    if value.chars().count() <= 300 {
        for p in value.split([',', ';', '\n', '،', '，', '、', '·', '|']) {
            if p.trim().is_empty() {
                continue;
            }
            let whole = add(p, None);
            let finer: Vec<_> = p.split(['(', ')', '/']).flat_map(|p| p.split(" - ")).flat_map(|p| p.split(" – ")).flat_map(|p| p.split(" — ")).collect();
            if finer.len() > 1 {
                finer.into_iter().filter(|p| !p.trim().is_empty()).for_each(|p| { add(p, Some(whole)); });
            }
        }
    }
    let mut ways = vec![];
    for (part, (p, _)) in parts.iter().enumerate() {
        let words: Vec<&str> = p.split_whitespace().collect();
        let counts = |w: &&str| w.chars().any(|c| c.is_numeric());
        // « 69001 Lyon », « Lyon 69001 », « 12 rue X 69001 Lyon »: the name is after the last number, or before the first
        let ends = match (words.iter().position(|w| counts(&w)), words.iter().rposition(|w| counts(&w))) {
            (Some(a), Some(b)) => vec![&words[..a], &words[b + 1..]],
            _ => vec![&words[..]],
        };
        for end in ends.into_iter().filter(|e| !e.is_empty()) {
            let mut push = |words: &[&str], after: &[&str]| {
                let name = fold(&words.join(" "));
                let after = (!after.is_empty()).then(|| after.join(" "));
                if let Some(short) = name.strip_suffix('市').filter(|s| !s.is_empty()) {
                    ways.push(Way { part, name: short.to_string(), after: after.clone() });
                }
                if !name.is_empty() {
                    ways.push(Way { part, name, after });
                }
            };
            push(end, &[]);
            for k in 1..end.len().min(4) {
                let (name, after) = end.split_at(end.len() - k);
                if !named(&after.join(" ")).is_empty() {
                    push(name, after);
                }
            }
        }
    }
    Text { parts, ways }
}

/// The countries and the regions that go by a name: there are two Congos.
#[derive(Default, Clone)]
pub(super) struct Named {
    pub(super) countries: Vec<&'static str>,
    pub(super) regions: Vec<Region>,
}

impl Named {
    pub(super) fn is_empty(&self) -> bool {
        self.countries.is_empty() && self.regions.is_empty()
    }
    fn holds(&self, c: &City) -> bool {
        self.countries.contains(&c.country) || self.regions.contains(&(c.country, c.region))
    }
    /// The country it is, or is in, when there is only one.
    pub(super) fn land(&self) -> Option<&'static str> {
        let mut all = self.countries.clone();
        if all.is_empty() {
            all.extend(self.regions.iter().map(|r| r.0));
            all.dedup();
        }
        if let [one] = all.as_slice() { Some(one) } else { None }
    }
}

pub(super) fn named(written: &str) -> Named {
    let (l, written) = (lands(), written.trim());
    let mut n = Named::default();
    let letters = written.trim_matches('.');
    if letters.len() == 2 && letters.bytes().all(|b| b.is_ascii_uppercase()) {
        let code = if letters == "UK" { "GB" } else { letters };
        n.countries.extend(l.countries.get(code).map(|c| c.code));
        let province = CANADA.iter().find(|(c, _)| *c == letters).map_or("", |(_, id)| id);
        n.regions.extend(l.regions.keys().filter(|r| **r == ("US", letters) || **r == ("CA", province)));
        return n;
    }
    // « 🇫🇷 »
    let flag: String = written.chars().filter_map(|c| char::from_u32((c as u32).checked_sub(0x1f1e6)? + 'A' as u32).filter(char::is_ascii_uppercase)).collect();
    if flag.len() == 2 && l.countries.contains_key(flag.as_str()) {
        n.countries.extend(l.countries.get(flag.as_str()).map(|c| c.code));
        return n;
    }
    let key = fold(written);
    n.countries = l.country_named.get(&key).cloned().unwrap_or_default();
    n.regions = l.region_named.get(&key).cloned().unwrap_or_default();
    n
}

/// The cities a text could be: one when it is sure.
fn read_city(text: &Text, country: Option<&Named>, known: &HashMap<String, Vec<City>>) -> Vec<City> {
    let parts: Vec<Named> = text.parts.iter().map(|(p, _)| named(p)).collect();
    let mut best: (usize, Vec<City>) = (0, vec![]);
    for way in &text.ways {
        let after = way.after.as_deref().map(named);
        for c in known.get(&way.name).into_iter().flatten() {
            // « Paris (France) » is also a part of its own: what holds the name says nothing of it
            let of = |n: usize| text.parts[n].1;
            let around = parts.iter().enumerate().filter(|(n, _)| *n != way.part && of(*n) != Some(way.part) && of(way.part) != Some(*n));
            let around: Vec<&Named> = around.map(|(_, n)| n).chain(after.as_ref()).chain(country).filter(|n| !n.is_empty()).collect();
            let agree = around.iter().filter(|n| n.holds(c)).count();
            // another country is written; or the name is the one of a country, and this city is elsewhere
            let itself = way.after.is_none() && !parts[way.part].countries.is_empty() && !parts[way.part].countries.contains(&c.country);
            if country.is_some_and(|n| !n.holds(c)) || agree == 0 && (itself || around.iter().any(|n| !n.countries.is_empty())) {
                continue;
            }
            if agree > best.0 {
                best = (agree, vec![]);
            }
            if agree == best.0 && !best.1.iter().any(|o| (o.lat, o.lon) == (c.lat, c.lon)) {
                best.1.push(*c);
            }
        }
    }
    best.1.sort_by_key(|c| std::cmp::Reverse(c.people));
    if let [first, second, ..] = best.1.as_slice() {
        if first.people / LARGER >= second.people.max(1) {
            best.1.truncate(1);
        }
    }
    best.1
}

/// The two halves a name could be made of, in every way.
fn halves(name: &str) -> impl Iterator<Item = (&str, &str)> {
    name.match_indices(' ').map(|(n, _)| (&name[..n], &name[n + 1..])).filter(|(a, b)| a.chars().count() > 2 && b.chars().count() > 2)
}

/// Two towns that are one now, « Évry-Courcouronnes », which the list may still have apart: the larger of the two, how many
/// live in both, and the name as it was written. They have to be next to each other: this is not a guess.
fn merged(e: &Entry, country: Option<&Named>, known: &HashMap<String, Vec<City>>) -> Option<(City, u32, String)> {
    let lands: Vec<Named> = e.text.parts.iter().map(|(p, _)| named(p)).chain(country.cloned()).filter(|n| !n.is_empty()).collect();
    let near = |a: &City, b: &City| {
        let (up, side) = (a.lat - b.lat, (a.lon - b.lon) * a.lat.to_radians().cos());
        a.country == b.country && (0.001..0.1).contains(&up.hypot(side))
    };
    pieces(&e.value).into_iter().rev().filter(|p| !street_like(p, false)).find_map(|p| {
        let name = fold(bare(p));
        let mut pairs = halves(&name).flat_map(|(a, b)| known.get(a).into_iter().flatten().flat_map(move |a| known.get(b).into_iter().flatten().map(move |b| (a, b))));
        let (a, b) = pairs.find(|(a, b)| near(a, b) && lands.iter().all(|n| n.holds(a)))?;
        Some((if a.people >= b.people { *a } else { *b }, a.people + b.people, bare(p).to_string()))
    })
}

// ── What is wrong ──

/// What the streets are called, in the languages of Hush. Those of German and of Chinese are the end of a word.
const STREETS: [&str; 49] = [
    "rue", "avenue", "av", "ave", "boulevard", "bd", "blvd", "place", "quai", "chemin", "impasse", "allee", "route", "cours", "square", "passage", "street", "road", "rd", "lane",
    "drive", "way", "court", "loop", "calle", "avenida", "plaza", "paseo", "carrer", "rua", "travessa", "praca", "largo", "via", "viale", "piazza", "platz", "weg", "allee", "ulitsa", "улица", "ул",
    "проспект", "переулок", "شارع", "طریق", "خیابان", "کوچه", "sokak",
];
const STREET_ENDS: [&str; 9] = ["strasse", "str", "gasse", "caddesi", "sokagi", "路", "街", "巷", "号"];

fn street_like(piece: &str, first: bool) -> bool {
    // the number of a house is short; a longer one is the code of a town
    let house = piece.split_whitespace().any(|w| w.starts_with(|c: char| c.is_numeric()) && w.chars().filter(|c| c.is_numeric()).count() <= if first { 4 } else { 3 });
    house || fold(piece).split(' ').any(|w| STREETS.contains(&w) || STREET_ENDS.iter().any(|e| w.ends_with(e)))
}

/// What is written, a street apart from the town after it, without the countries and the regions.
fn pieces(value: &str) -> Vec<&str> {
    let mut all = vec![];
    for p in value.split([',', ';', '\n', '،', '，', '、', '·', '|', '(', ')']).map(str::trim).filter(|p| !p.is_empty()) {
        // « 12 rue X 69001 Lyon »: the code of a town is between the two
        let code = p.split_whitespace().filter(|w| w.len() >= 4 && w.chars().all(|c| c.is_ascii_digit() || c == '-')).last().map(|w| w.as_ptr() as usize - p.as_ptr() as usize);
        match code {
            Some(at) if at > 0 && p[at..].contains(char::is_whitespace) => all.extend([p[..at].trim(), p[at..].trim()]),
            _ => all.push(p),
        }
    }
    all.retain(|p| named(p).is_empty() && p.chars().any(char::is_alphabetic));
    all
}

/// The name in a piece, without the code before or after it.
fn bare(piece: &str) -> &str {
    let number = |w: &str| w.chars().any(char::is_numeric);
    let mut p = piece.trim();
    while let Some((w, rest)) = p.split_once(char::is_whitespace).filter(|(w, _)| number(w)) {
        let _ = w;
        p = rest.trim_start();
    }
    while let Some((rest, _)) = p.rsplit_once(char::is_whitespace).filter(|(_, w)| number(w)) {
        p = rest.trim_end();
    }
    p
}

/// Whether a piece is the name of a city Hush has, wherever it is.
fn is_city(piece: &str, known: &HashMap<String, Vec<City>>) -> bool {
    cut(piece).ways.iter().any(|w| known.contains_key(&w.name))
}

/// Why no city was read in a detail, and the words it comes from.
fn trouble(e: &Entry, many: bool, known: &HashMap<String, Vec<City>>) -> (Trouble, Option<String>) {
    let all = pieces(&e.value);
    let said = |p: &str| Some(bare(p).to_string());
    if let Some(p) = all.iter().rev().find(|p| is_city(p, known)) {
        return (if many { Trouble::CityMany } else { Trouble::CityElsewhere }, said(p));
    }
    if many {
        return (Trouble::CityMany, None);
    }
    // the title of a card is seldom the name of a city
    match all.iter().enumerate().rev().find(|(n, p)| !street_like(p, *n == 0 && all.len() > 1)) {
        Some((_, p)) if e.kind != Kind::Title => (Trouble::CityUnknown, said(p)),
        _ => (Trouble::CityMissing, None),
    }
}

/// The street of a group whose city is known.
fn street(group: &[Entry], known: &HashMap<String, Vec<City>>) -> Option<String> {
    group.iter().filter(|e| matches!(e.kind, Kind::Address | Kind::Place)).find_map(|e| {
        let all = pieces(&e.value);
        all.iter().enumerate().find(|(n, p)| !is_city(p, known) && street_like(p, *n == 0)).map(|(_, p)| p.to_string())
    })
}

// ── The cards ──

/// What a detail says of a place, the most precise first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Kind {
    Coordinates,
    Address,
    Place,
    City,
    Title,
    Country,
}

/// The kind of a detail, and whether it is one of the catalog (DetailFields.swift) or a name someone made up.
fn kind(name: &str) -> Option<(Kind, bool)> {
    Some(match fold(name).as_str() {
        "coordonnees" => (Kind::Coordinates, true),
        "adresse" => (Kind::Address, true),
        "lieu" => (Kind::Place, true),
        "ville" => (Kind::City, true),
        "pays" => (Kind::Country, true),
        "coordinates" | "gps" | "coordenadas" | "koordinaten" | "koordinat" | "koordinatlar" | "координаты" | "احداثیات" | "مختصات" | "坐标" | "position" => (Kind::Coordinates, false),
        "address" | "direccion" | "endereco" | "adres" | "адрес" | "عنوان" | "العنوان" | "ادرس" | "نشانی" | "地址" | "domicile" => (Kind::Address, false),
        "place" | "location" | "localisation" | "lugar" | "local" | "ort" | "место" | "مکان" | "المکان" | "yer" | "konum" | "地点" => (Kind::Place, false),
        "city" | "ciudad" | "cidade" | "stadt" | "город" | "مدینه" | "المدینه" | "شهر" | "sehir" | "城市" => (Kind::City, false),
        "country" | "pais" | "land" | "страна" | "بلد" | "البلد" | "کشور" | "ulke" | "国家" => (Kind::Country, false),
        _ => return None,
    })
}

struct Entry {
    kind: Kind,
    field: Option<String>,
    value: String,
    /// It is told when it is not understood.
    known: bool,
    text: Text,
}

fn entry(kind: Kind, field: Option<String>, value: &str, known: bool) -> Entry {
    // the address of a wallet or of a site is not one of a street
    let elsewhere = value.contains('@') || value.contains("://") || !value.trim().contains(' ') && value.len() > 24 && value.is_ascii();
    let elsewhere = elsewhere && !matches!(kind, Kind::Coordinates | Kind::Country);
    let text = if elsewhere || matches!(kind, Kind::Coordinates | Kind::Country) { Text { parts: vec![], ways: vec![] } } else { cut(value) };
    Entry { kind, field, value: value.trim().to_string(), known: known && !elsewhere, text }
}

/// The details of a card that speak of the same place: « Ville » and « Pays », then « Ville #2 » and « Pays #2 ».
fn groups(i: &Item) -> Vec<Vec<Entry>> {
    let mut all: Vec<(String, Vec<Entry>)> = vec![];
    let mut add = |of: String, e: Entry| match all.iter_mut().find(|(k, _)| *k == of) {
        Some((_, list)) => list.push(e),
        None => all.push((of, vec![e])),
    };
    for f in i.fields.iter().filter(|f| !f.value.trim().is_empty()) {
        let (name, whole) = (base(f.name.trim()), f.name.trim());
        let number = &whole[name.len()..];
        if fold(name) == "lieu de naissance" {
            // someone may be born far from where they live
            add(format!("born{number}"), entry(Kind::Place, Some(f.name.clone()), &f.value, true));
        } else if let Some((k, known)) = kind(name) {
            add(number.to_string(), entry(k, Some(f.name.clone()), &f.value, known));
        }
    }
    if i.kind == ItemKind::Entity && i.entity_type.as_deref().is_some_and(|t| matches!(t.to_lowercase().as_str(), "lieu" | "place")) {
        add(String::new(), entry(Kind::Title, None, &i.title, true));
    }
    all.into_iter()
        .map(|(_, mut g)| {
            g.sort_by_key(|e| e.kind);
            g
        })
        .collect()
}

fn spot(item: Uuid, e: &Entry) -> Spot {
    Spot { item, field: e.field.clone(), value: e.value.clone(), precision: None, lat: None, lon: None, city: None, country: None, country_name: None, choices: vec![], trouble: None, part: None, around: None }
}

/// The column of names of a language, English for one Hush does not have.
pub(super) fn column(lang: &str) -> usize {
    LANGS.iter().position(|l| lang.split(['-', '_']).next() == Some(*l)).unwrap_or(2)
}

pub(super) fn spots(items: &[Item], lang: &str) -> Vec<Spot> {
    let lang = column(lang);
    let cards: Vec<(Uuid, Vec<Vec<Entry>>)> = items.iter().map(|i| (i.uuid, groups(i))).collect();
    let wanted = cards.iter().flat_map(|(_, g)| g.iter().flatten()).flat_map(|e| &e.text.ways)
        .flat_map(|w| [w.name.clone()].into_iter().chain(halves(&w.name).flat_map(|(a, b)| [a.to_string(), b.to_string()])))
        .collect();
    let known = cities(&wanted);
    let (mut seen, mut misread) = (vec![], vec![]);
    for (item, group) in cards.iter().flat_map(|(i, gs)| gs.iter().map(move |g| (*i, g))) {
        let (place, missed) = locate(item, group, &known, lang);
        seen.extend(place);
        misread.extend(missed);
    }
    seen.append(&mut misread);
    seen
}

/// The place of one group of details, and the one that should have said more.
fn locate(item: Uuid, group: &[Entry], known: &HashMap<String, Vec<City>>, lang: usize) -> (Option<Spot>, Option<Spot>) {
    let l = lands();
    let land = group.iter().find(|e| e.kind == Kind::Country).map(|e| (e, named(&e.value)));
    let country = land.as_ref().map(|(_, n)| n).filter(|n| !n.is_empty());
    let mut missed: Option<Spot> = None;
    // a choice says more than an unknown name, which says more than a street alone
    let weight = |s: &Spot| if !s.choices.is_empty() { 3 } else if s.trouble == Some(Trouble::CityMissing) { 1 } else { 2 };
    let mut miss = |e: &Entry, choices: Vec<Choice>| {
        let (why, part) = if e.kind == Kind::Coordinates { (Trouble::Coordinates, None) } else { trouble(e, !choices.is_empty(), known) };
        let s = Spot { choices, trouble: Some(why), part, ..spot(item, e) };
        if e.known && missed.as_ref().is_none_or(|m| weight(m) < weight(&s)) {
            missed = Some(s);
        }
    };
    let lost = |e: &Entry| Spot { trouble: Some(if named(&e.value).is_empty() { Trouble::CountryUnknown } else { Trouble::CountryMany }), ..spot(item, e) };
    let name = |s: Spot, code: &'static str| Spot { country: Some(code.to_string()), country_name: l.countries.get(code).map(|c| c.names.shown(lang).to_string()), ..s };
    let (mut exact, mut city): (Option<Spot>, Option<Spot>) = (None, None);
    for e in group.iter().filter(|e| e.kind != Kind::Country) {
        if let Some((lat, lon)) = coordinates(&e.value) {
            if exact.is_none() {
                exact = Some(Spot { precision: Some(Precision::Exact), lat: Some(lat), lon: Some(lon), ..spot(item, e) });
            }
            continue;
        }
        if e.kind == Kind::Coordinates {
            miss(e, vec![]);
            continue;
        }
        if city.is_some() {
            continue;
        }
        let read = read_city(&e.text, country, known);
        let one = match read.as_slice() {
            [c] => Some((*c, c.people, c.names.shown(lang).to_string())),
            [] => merged(e, country, known),
            _ => None,
        };
        if let Some((c, people, called)) = one {
            let around = Some((2.5 + f64::from(people).sqrt() * 0.0045).min(12.0));
            city = Some(name(Spot { precision: Some(Precision::City), lat: Some(c.lat), lon: Some(c.lon), city: Some(called), around, ..spot(item, e) }, c.country));
            continue;
        }
        match read.as_slice() {
            // nothing else to say of a card that is only a name
            [] if e.kind == Kind::Title && group.len() > 1 => {}
            many => miss(e, many.iter().take(MOST_CHOICES).map(|c| choice(c, lang)).collect()),
        }
    }
    // coordinates that were not understood are told whatever else is known; the rest, only when no city is
    let told = missed.take().filter(|m| exact.is_none() && (city.is_none() || group.iter().any(|e| e.kind == Kind::Coordinates && e.field == m.field)));
    let by_country = |s: Spot| match country.and_then(Named::land) {
        Some(code) => name(s, code),
        None => s,
    };
    if let Some(s) = exact {
        let s = match city {
            Some(c) => Spot { city: c.city, country: c.country, country_name: c.country_name, ..s },
            None => by_country(s),
        };
        return (Some(s), told);
    }
    if let Some(s) = city {
        let part = street(group, known);
        return (Some(Spot { trouble: part.as_ref().map(|_| Trouble::Street), around: s.around.filter(|_| part.is_some()), part, ..s }), told);
    }
    // « Lieu : France »: a country, where a city could be
    let written = group.iter().filter(|e| !matches!(e.kind, Kind::Country | Kind::Coordinates)).find_map(|e| {
        let n = e.text.parts.iter().rev().map(|(p, _)| named(p)).find(|n| !n.countries.is_empty())?.land()?;
        // an address said more than its country, and that was not understood
        Some((e, n, e.text.parts.len() == 1))
    });
    let (from, code, whole) = match (&land, country, written) {
        (Some((e, _)), Some(n), _) => (*e, n.land(), false),
        (_, None, Some((e, code, whole))) => (e, Some(code), whole),
        (land, _, _) => {
            // nothing is known: the first detail that should have said it
            return (None, told.or_else(|| land.as_ref().filter(|(e, _)| e.known).map(|(e, _)| lost(e))));
        }
    };
    let found = code.and_then(|c| l.countries.get(c)).map(|c| name(Spot { precision: Some(Precision::Country), lat: Some(c.lat), lon: Some(c.lon), ..spot(item, from) }, c.code));
    match found {
        None => (None, told.or_else(|| from.known.then(|| lost(from)))),
        found => (found, told.filter(|_| !whole)),
    }
}

/// « Springfield, Illinois, États-Unis »
fn choice(c: &City, lang: usize) -> Choice {
    let l = lands();
    let mut label = vec![c.names.shown(lang)];
    label.extend(l.regions.get(&(c.country, c.region)).map(|n| n.shown(lang)));
    label.extend(l.countries.get(c.country).map(|c| c.names.shown(lang)));
    label.dedup();
    Choice { label: label.join(", "), lat: c.lat, lon: c.lon }
}

impl Vault {
    /// Where the cards of a project are, then the details that were not understood. The names are in this language.
    pub fn places(&mut self, inv: Uuid, lang: &str) -> Result<Vec<Spot>> {
        Ok(spots(&self.items(inv)?, lang))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Field;

    fn card(fields: &[(&str, &str)]) -> Item {
        titled("personne", "Nadia Ferel", fields)
    }
    fn titled(kind: &str, title: &str, fields: &[(&str, &str)]) -> Item {
        let mut i: Item = serde_json::from_value(serde_json::json!({
            "uuid": Uuid::new_v4(), "kind": "entity", "entity_type": kind, "title": title, "created": "2026-01-01T00:00:00Z", "added_by": "x"
        }))
        .unwrap();
        i.fields = fields.iter().map(|(n, v)| Field::new(*n, *v)).collect();
        i
    }
    /// « Lyon/FR », « /FR » for a country alone, « ? » for what was not understood, « ?3 » when it could be three.
    fn told(cards: &[Item]) -> Vec<String> {
        let mut of: HashMap<Uuid, Vec<String>> = HashMap::new();
        for s in spots(cards, "fr") {
            of.entry(s.item).or_default().push(match (s.precision, s.choices.len()) {
                (None, 0) => "?".into(),
                (None, n) => format!("?{n}"),
                (Some(Precision::Exact), _) => format!("{:.3},{:.3}", s.lat.unwrap(), s.lon.unwrap()),
                (Some(_), _) => format!("{}/{}", s.city.as_deref().unwrap_or(""), s.country.as_deref().unwrap()),
            });
        }
        cards.iter().map(|c| of.remove(&c.uuid).unwrap_or_default().join(" ")).collect()
    }
    /// Each value on a card of its own, in this detail, and what is understood of it.
    fn each(field: &str, values: &[(&str, &str)]) {
        let cards: Vec<_> = values.iter().map(|(v, _)| card(&[(field, v)])).collect();
        for ((v, want), got) in values.iter().zip(told(&cards)) {
            assert_eq!(got, *want, "{field}: {v}");
        }
    }

    #[test]
    fn coordinates_as_people_write_them() {
        for v in [
            "48.8566, 2.3522", "48.8566,2.3522", "48.8566 2.3522", "48,8566 ; 2,3522", "48,8566, 2,3522", "48,8566 2,3522", "(48.8566, 2.3522)", "geo:48.8566,2.3522?z=12",
            "48.8566° N, 2.3522° E", "48.8566N 2.3522E", "N 48.8566 E 2.3522", "2.3522 E, 48.8566 N", "48°51'23.76\"N 2°21'7.92\"E", "48° 51′ 23.76″ N, 2° 21′ 7.92″ E",
            "https://www.google.com/maps/@48.8566,2.3522,15z", "https://maps.google.com/?q=48.8566,2.3522", "https://www.openstreetmap.org/#map=17/48.8566/2.3522",
        ] {
            let (lat, lon) = coordinates(v).unwrap_or_else(|| panic!("{v}"));
            assert!((lat - 48.8566).abs() < 1e-4 && (lon - 2.3522).abs() < 1e-4, "{v}: {lat}, {lon}");
        }
        assert_eq!(coordinates("33.5731 S, 7.5898 O"), Some((-33.5731, -7.5898)));
        assert_eq!(coordinates("-33.87, 151.21"), Some((-33.87, 151.21)));
        for v in ["", "48", "48, 2", "0, 0", "0.0, 0.0", "95.1, 2.3", "48.8, 200.5", "48.8566", "Lyon", "1.2.3, 4.5", "48°75'N 2°E", "48 N 50 N", "12 rue X", "192.168.1.1", "https://exemple.org/48.85,2.35"] {
            assert_eq!(coordinates(v), None, "{v}");
        }
    }

    #[test]
    fn cities_as_people_write_them() {
        let lyon = ["Lyon", " lyon ", "LYON", "Lyon, France", "Lyon (France)", "Lyon France", "Lyon - France", "69001 Lyon", "Lyon 69001", "Лион", "里昂", "Lyon, FR", "Lyon 3e"];
        each("Ville", &lyon.map(|v| (v, "Lyon/FR")));
        each("Ville", &[
            ("Lisbonne", "Lisbonne/PT"), ("Lisboa", "Lisbonne/PT"), ("Lissabon", "Lisbonne/PT"), ("Köln", "Cologne/DE"), ("koln", "Cologne/DE"), ("São Paulo", "São Paulo/BR"),
            ("St-Étienne", "Saint-Étienne/FR"), ("Saint Etienne", "Saint-Étienne/FR"), ("New York", "New York/US"), ("New York, NY", "New York/US"), ("Los Angeles, CA", "Los Angeles/US"),
            ("القاهرة", "Le Caire/EG"), ("تهران", "Téhéran/IR"), ("上海市", "Shanghai/CN"), ("İstanbul", "Istanbul/TR"), ("Singapour", "Singapour/SG"), ("Luxembourg", "Luxembourg/LU"),
            ("Paris", "Paris/FR"), ("Paris, Texas", "Paris/US"), ("Paris, TX", "Paris/US"), ("Springfield, Illinois", "Springfield/US"), ("Springfield IL 62701", "Springfield/US"),
            ("Toronto, ON", "Toronto/CA"), ("Peru, Illinois", "Peru/US"), ("Tbilisi, Georgia", "Tbilissi/GE"), ("Atlanta, Georgia", "Atlanta/US"), ("Pointe-Noire, Congo", "Pointe-Noire/CG"),
            ("France", "/FR"), ("chez Paul", "?"), ("zone 4", "?"), ("Xyzzy", "?"), ("?", "?"), ("", ""), ("Lyon, Allemagne", "/DE ?"), ("Springfield", "?11"),
        ]);
    }

    #[test]
    fn an_address_is_in_its_city() {
        each("Adresse", &[
            ("12 rue de Lyon, 75012 Paris", "Paris/FR"), ("12 rue de Lyon 75012 Paris", "Paris/FR"), ("12 rue de la Paix\n75002 Paris\nFrance", "Paris/FR"),
            ("10 Downing Street, London SW1A 2AA, UK", "Londres/GB"), ("1600 Pennsylvania Avenue NW, Washington, DC 20500", "Washington/US"),
            ("Avenida da Liberdade 110, 1269-046 Lisboa, Portugal", "Lisbonne/PT"), ("Unter den Linden 77, 10117 Berlin", "Berlin/DE"),
            ("1 Infinite Loop, Cupertino, CA 95014, USA", "Cupertino/US"), ("1 Raffles Place, Singapore", "Singapour/SG"),
            ("12 rue de Lyon", "?"), ("zone 4, entrepôt B", "?"), ("3 rue des Lilas", "?"), ("12 rue des Lilas, France", "/FR ?"),
            // not the address of a street
            ("0x71C7656EC7ab88b098defB751B7401B5f6d8976F", ""), ("nadia@exemple.org", ""), ("https://exemple.org/lyon", ""),
        ]);
    }

    #[test]
    fn countries_as_people_write_them() {
        each("Pays", &["FR", "FRA", "France", "france", "Frankreich", "法国", "🇫🇷"].map(|v| (v, "/FR")));
        each("Pays", &[("Allemagne", "/DE"), ("UK", "/GB"), ("États-Unis", "/US"), ("Congo-Kinshasa", "/CD"), ("Atlantide", "?")]);
        // two countries go by that name
        each("Pays", &[("Congo", "?")]);
        // the names Hush shows are each understood, but those few that two countries share
        let l = lands();
        let shared = l.countries.values().flat_map(|c| (0..LANGS.len()).map(move |i| (c, c.names.shown(i)))).filter(|(c, n)| named(n).land() != Some(c.code));
        assert!(shared.map(|(c, _)| c.code).all(|c| ["CG", "CD", "SX", "MF"].contains(&c)));
    }

    #[test]
    fn a_card_says_its_place_with_all_its_details() {
        let cases: &[(&[(&str, &str)], &str)] = &[
            (&[("Pays", "Canada"), ("Ville", "Paris")], "Paris/CA"),
            (&[("Ville", "Lyon"), ("Pays", "Allemagne")], "/DE ?"),
            (&[("Ville", "Springfield"), ("Pays", "États-Unis")], "/US ?11"),
            (&[("Adresse", "3 rue des Lilas"), ("Ville", "Lyon")], "Lyon/FR"),
            (&[("Adresse", "3 rue des Lilas"), ("Pays", "France")], "/FR ?"),
            (&[("Coordonnées", "38.7066, -9.1456"), ("Ville", "Lisbonne")], "38.707,-9.146"),
            (&[("Coordonnées", "au port"), ("Ville", "Lisbonne")], "Lisbonne/PT ?"),
            (&[("Lieu de naissance", "Tunis"), ("Ville", "Lyon"), ("Pays", "France")], "Tunis/TN Lyon/FR"),
            (&[("Ville", "Lyon"), ("Ville #2", "Berlin"), ("Pays #2", "Allemagne")], "Lyon/FR Berlin/DE"),
            (&[("Adresse IP", "203.0.113.24"), ("Nationalité", "Française"), ("Notes", "Lyon")], ""),
            // a name someone made up: only what is understood
            (&[("City", "Lyon")], "Lyon/FR"),
            (&[("City", "là-bas")], ""),
        ];
        let mut cards: Vec<_> = cases.iter().map(|(f, _)| card(f)).collect();
        // the title of a place
        cards.extend([titled("lieu", "Rotterdam", &[]), titled("lieu", "Entrepôt du port", &[]), titled("lieu", "Entrepôt", &[("Pays", "Pays-Bas")]), titled("personne", "Paris", &[])]);
        let want: Vec<_> = cases.iter().map(|(_, w)| *w).chain(["Rotterdam/NL", "?", "/NL", ""]).collect();
        assert_eq!(told(&cards), want);
    }

    #[test]
    fn towns_that_became_one() {
        each("Ville", &[("Évry-Courcouronnes", "Évry-Courcouronnes/FR"), ("evry courcouronnes", "evry courcouronnes/FR"), ("91000 Évry-Courcouronnes, France", "Évry-Courcouronnes/FR"),
            // far from each other, elsewhere, or only one of them
            ("Lyon-Marseille", "?"), ("Évry-Courcouronnes, Allemagne", "/DE ?"), ("Évry-Xyzzy", "?"), ("Paris-Lyon", "?")]);
        each("Adresse", &[("4 rue des Lilas, 91000 Évry-Courcouronnes", "Évry-Courcouronnes/FR"), ("12 avenue Lyon Villeurbanne", "?")]);
        assert_eq!(told(&[card(&[("Ville", "Évry-Courcouronnes"), ("Adresse", "4 Place. des Lilas"), ("Code postal", "91000"), ("Pays", "France")])]), ["Évry-Courcouronnes/FR"]);
    }

    /// What is wrong is told, with the words it comes from.
    #[test]
    fn what_is_wrong_is_told() {
        use Trouble::*;
        let cases: &[(&[(&str, &str)], Option<(Trouble, &str)>)] = &[
            (&[("Adresse", "12 rue des Lilas")], Some((CityMissing, ""))),
            (&[("Adresse", "12 rue des Lilas, France")], Some((CityMissing, ""))),
            (&[("Adresse", "12 rue de Lyon")], Some((CityMissing, ""))),
            (&[("Adresse", "Hauptstraße 4")], Some((CityMissing, ""))),
            (&[("Adresse", "12 rue des Lilas, 69001 Lyom")], Some((CityUnknown, "Lyom"))),
            (&[("Adresse", "12 rue des Lilas 69001 Lyom, France")], Some((CityUnknown, "Lyom"))),
            (&[("Ville", "Xyzzy")], Some((CityUnknown, "Xyzzy"))),
            (&[("Adresse", "3 rue des Lilas"), ("Ville", "Lyom")], Some((CityUnknown, "Lyom"))),
            (&[("Ville", "Lyon, Allemagne")], Some((CityElsewhere, "Lyon"))),
            (&[("Ville", "Lyon"), ("Pays", "Allemagne")], Some((CityElsewhere, "Lyon"))),
            (&[("Adresse", "4 Main Street, Springfield")], Some((CityMany, "Springfield"))),
            (&[("Pays", "Atlantide")], Some((CountryUnknown, ""))),
            (&[("Pays", "Congo")], Some((CountryMany, ""))),
            (&[("Coordonnées", "au port")], Some((Coordinates, ""))),
            (&[("Adresse", "12 rue de Lyon, 75012 Paris")], Some((Street, "12 rue de Lyon"))),
            (&[("Adresse", "12 rue de Lyon 75012 Paris")], Some((Street, "12 rue de Lyon"))),
            (&[("Adresse", "1600 Pennsylvania Avenue NW, Washington, DC 20500")], Some((Street, "1600 Pennsylvania Avenue NW"))),
            (&[("Adresse", "3 rue des Lilas"), ("Ville", "Lyon")], Some((Street, "3 rue des Lilas"))),
            (&[("Adresse", "69001 Lyon")], None),
            (&[("Adresse", "1000 Bruxelles")], None),
            (&[("Ville", "Lyon")], None),
            (&[("Adresse", "3 rue des Lilas"), ("Coordonnées", "45.76, 4.84")], None),
        ];
        for (fields, want) in cases {
            let all = spots(&[card(fields)], "fr");
            let got = all.iter().find_map(|s| s.trouble.map(|t| (t, s.part.as_deref().unwrap_or(""))));
            assert_eq!(got, *want, "{fields:?}");
            // what was not understood always says why, in words that were written
            assert!(all.iter().all(|s| s.precision.is_some() || s.trouble.is_some()), "{fields:?}");
            assert!(all.iter().all(|s| s.part.as_ref().is_none_or(|p| fields.iter().any(|f| f.1.contains(p.as_str())))), "{fields:?}");
        }
    }

    /// Whatever the language, what Hush offers to write is understood, and is the same city.
    #[test]
    fn what_is_chosen_is_understood() {
        let labels: Vec<Choice> = lands().cities.lines().step_by(97).flat_map(|line| {
            let c: Vec<_> = line.splitn(6, '\t').collect();
            let c = City { country: c[0], region: c[1], lat: c[2].parse().unwrap(), lon: c[3].parse().unwrap(), people: 0, names: Names(c[5]) };
            (0..LANGS.len()).map(move |lang| choice(&c, lang))
        }).collect();
        let cards: Vec<_> = labels.iter().map(|c| card(&[("Ville", &c.label)])).collect();
        let got: HashMap<Uuid, Spot> = spots(&cards, "fr").into_iter().map(|s| (s.item, s)).collect();
        let lost: Vec<_> = cards.iter().zip(&labels).filter(|(i, c)| got.get(&i.uuid).is_none_or(|s| s.precision != Some(Precision::City) || s.lat != Some(c.lat))).map(|(_, c)| &c.label).collect();
        // two towns of one name in one region cannot be told apart, and only the largest is offered
        assert!(lost.len() * 50 < labels.len(), "{lost:?}");
    }
}
