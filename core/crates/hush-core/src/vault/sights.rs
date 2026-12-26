//! What a detail of a card can show on a map: an address, a city, a quarter, a region, a country, a time zone, an IP address or a trip.
//! Read without Internet, from places.bin and areas.bin (scripts/places.py). What could be two places, or none, shows nothing.

use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::atlas::outlines;
use super::places::{column, fold, lands, named, spots, Names, Precision, Spot, Trouble};
use super::timeline::base;
use crate::model::{Field, Item};

/// A card, or a detail being written on it.
#[derive(Debug, Clone, Deserialize)]
pub struct Card {
    pub id: String,
    /// Its type, when it is an entity.
    #[serde(default)]
    pub kind: Option<String>,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub fields: Vec<Field>,
}

/// A place a detail speaks of.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Sight {
    pub card: String,
    /// The detail it is in. None: the title of the card.
    pub field: Option<String>,
    /// As it was written.
    pub value: String,
    /// address, coordinates, quarter, district, city, commune, postal, department, region, country, continent, zone, ip or trip.
    pub kind: &'static str,
    pub title: String,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub city: Option<String>,
    /// Its two letters.
    pub country: Option<String>,
    pub country_name: Option<String>,
    pub region_name: Option<String>,
    pub department: Option<String>,
    pub people: Option<u32>,
    /// « Europe/Paris »: that of the nearest city of the same country.
    pub zone: Option<String>,
    /// What to ask `area` for: the code of a region or of a department, or the two letters of a continent.
    pub key: Option<String>,
    /// The street or the quarter to look for on the map, and how far from the middle of the city it may be, in km.
    pub part: Option<String>,
    pub around: Option<f64>,
    /// The middle of the districts beside this one, latitude then longitude: it stops half way to them.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub beside: Vec<(f64, f64)>,
    /// Of a trip: where it goes by, from the first to the last.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub stops: Vec<Stop>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Stop {
    /// As it was written.
    pub value: String,
    pub name: String,
    /// None: Hush does not know it.
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub country: Option<String>,
    pub zone: Option<String>,
}

// ── What comes with the app ──

/// The cities of a part of a country.
struct Part {
    country: &'static str,
    region: &'static str,
    department: &'static str,
    zone: &'static str,
    points: Vec<(f32, f32)>,
}

struct Quarter {
    country: &'static str,
    lat: f64,
    lon: f64,
}

struct Areas {
    parts: Vec<Part>,
    quarters: Vec<Quarter>,
    quarter_named: HashMap<String, Vec<usize>>,
}

fn areas() -> &'static Areas {
    static AREAS: OnceLock<Areas> = OnceLock::new();
    AREAS.get_or_init(|| {
        let raw = miniz_oxide::inflate::decompress_to_vec(include_bytes!("areas.bin")).expect("areas.bin");
        let text: &'static str = Box::leak(String::from_utf8(raw).expect("areas.bin").into_boxed_str());
        let mut a = Areas { parts: vec![], quarters: vec![], quarter_named: HashMap::new() };
        for line in text.lines() {
            let c: Vec<&'static str> = line.split('\t').collect();
            match c.as_slice() {
                ["P", country, region, department, zone, steps] => {
                    let steps: Vec<i32> = steps.split(' ').filter_map(|n| n.parse().ok()).collect();
                    let points = steps.chunks_exact(2).scan((0, 0), |at, s| {
                        *at = (at.0 + s[0], at.1 + s[1]);
                        Some((at.0 as f32 / 100.0, at.1 as f32 / 100.0))
                    });
                    a.parts.push(Part { country, region, department, zone, points: points.collect() });
                }
                ["Q", country, lat, lon, names] => {
                    let n = a.quarters.len();
                    for key in names.split('|').map(fold).filter(|k| !k.is_empty()).collect::<HashSet<_>>() {
                        a.quarter_named.entry(key).or_default().push(n);
                    }
                    a.quarters.push(Quarter { country, lat: lat.parse().unwrap_or(0.0), lon: lon.parse().unwrap_or(0.0) });
                }
                _ => {}
            }
        }
        a
    })
}

/// The departments of France: their code, their name, and the city that runs them.
const DEPARTMENTS: &str = "01|Ain|Bourg-en-Bresse;02|Aisne|Laon;03|Allier|Moulins;04|Alpes-de-Haute-Provence|Digne-les-Bains;05|Hautes-Alpes|Gap;06|Alpes-Maritimes|Nice;07|Ardèche|Privas;08|Ardennes|Charleville-Mézières;09|Ariège|Foix;10|Aube|Troyes;11|Aude|Carcassonne;12|Aveyron|Rodez;13|Bouches-du-Rhône|Marseille;14|Calvados|Caen;15|Cantal|Aurillac;16|Charente|Angoulême;17|Charente-Maritime|La Rochelle;18|Cher|Bourges;19|Corrèze|Tulle;2A|Corse-du-Sud|Ajaccio;2B|Haute-Corse|Bastia;21|Côte-d'Or|Dijon;22|Côtes-d'Armor|Saint-Brieuc;23|Creuse|Guéret;24|Dordogne|Périgueux;25|Doubs|Besançon;26|Drôme|Valence;27|Eure|Évreux;28|Eure-et-Loir|Chartres;29|Finistère|Quimper;30|Gard|Nîmes;31|Haute-Garonne|Toulouse;32|Gers|Auch;33|Gironde|Bordeaux;34|Hérault|Montpellier;35|Ille-et-Vilaine|Rennes;36|Indre|Châteauroux;37|Indre-et-Loire|Tours;38|Isère|Grenoble;39|Jura|Lons-le-Saunier;40|Landes|Mont-de-Marsan;41|Loir-et-Cher|Blois;42|Loire|Saint-Étienne;43|Haute-Loire|Le Puy-en-Velay;44|Loire-Atlantique|Nantes;45|Loiret|Orléans;46|Lot|Cahors;47|Lot-et-Garonne|Agen;48|Lozère|Mende;49|Maine-et-Loire|Angers;50|Manche|Saint-Lô;51|Marne|Châlons-en-Champagne;52|Haute-Marne|Chaumont;53|Mayenne|Laval;54|Meurthe-et-Moselle|Nancy;55|Meuse|Bar-le-Duc;56|Morbihan|Vannes;57|Moselle|Metz;58|Nièvre|Nevers;59|Nord|Lille;60|Oise|Beauvais;61|Orne|Alençon;62|Pas-de-Calais|Arras;63|Puy-de-Dôme|Clermont-Ferrand;64|Pyrénées-Atlantiques|Pau;65|Hautes-Pyrénées|Tarbes;66|Pyrénées-Orientales|Perpignan;67|Bas-Rhin|Strasbourg;68|Haut-Rhin|Colmar;69|Rhône|Lyon;70|Haute-Saône|Vesoul;71|Saône-et-Loire|Mâcon;72|Sarthe|Le Mans;73|Savoie|Chambéry;74|Haute-Savoie|Annecy;75|Paris|Paris;76|Seine-Maritime|Rouen;77|Seine-et-Marne|Melun;78|Yvelines|Versailles;79|Deux-Sèvres|Niort;80|Somme|Amiens;81|Tarn|Albi;82|Tarn-et-Garonne|Montauban;83|Var|Toulon;84|Vaucluse|Avignon;85|Vendée|La Roche-sur-Yon;86|Vienne|Poitiers;87|Haute-Vienne|Limoges;88|Vosges|Épinal;89|Yonne|Auxerre;90|Territoire de Belfort|Belfort;91|Essonne|Évry-Courcouronnes;92|Hauts-de-Seine|Nanterre;93|Seine-Saint-Denis|Bobigny;94|Val-de-Marne|Créteil;95|Val-d'Oise|Pontoise";

/// Its code, its name and the city that runs it.
type Department = (&'static str, &'static str, &'static str);

fn departments() -> impl Iterator<Item = Department> {
    DEPARTMENTS.split(';').filter_map(|d| {
        let mut c = d.split('|');
        Some((c.next()?, c.next()?, c.next()?))
    })
}

/// « Isère », « 38 », « Isère (38) » or « 2A ».
fn department(value: &str) -> Option<Department> {
    let key = fold(value);
    departments().find(|(code, name, _)| {
        let (code, name) = (fold(code), fold(name));
        key == name || key == code || key == format!("{name} {code}") || key == format!("{code} {name}")
    })
}

const CONTINENTS: [(&str, &str); 7] = [
    ("EU", "AD AL AT AX BA BE BG BY CH CY CZ DE DK EE ES FI FO FR GB GG GI GR HR HU IE IM IS IT JE XK LI LT LU LV MC MD ME MK MT NL NO PL PT RO RS RU SE SI SJ SK SM UA VA"),
    ("AS", "AE AF AM AZ BD BH BN BT CC CN GE HK ID IL IN IO IQ IR JO JP KG KH KP KR KW KZ LA LB LK MM MN MO MV MY NP OM PH PK PS QA SA SG SY TH TJ TM TR TW UZ VN YE"),
    ("NA", "AG AI AW BB BL BM BQ BS BZ CA CR CU CW DM DO GD GL GP GT HN HT JM KN KY LC MF MQ MS MX NI PA PM PR SV SX TC TT US VC VG VI"),
    ("AF", "AO BF BI BJ BW CD CF CG CI CM CV DJ DZ EG EH ER ET GA GH GM GN GQ GW KE KM LR LS LY MA MG ML MR MU MW MZ NA NE NG RE RW SC SD SS SH SL SN SO ST SZ TD TG TN TZ UG YT ZA ZM ZW"),
    ("AN", "AQ BV GS HM TF"),
    ("SA", "AR BO BR CL CO EC FK GF GY PE PY SR UY VE"),
    ("OC", "AS AU CK CX FJ FM GU KI MH MP NC NF NR NU NZ PF PG PN PW SB TK TL TO TV UM VU WF WS"),
];
/// What to look at, for those that go over the date line or whose countries reach far out of them: west, south, east, north.
const CONTINENT_BOXES: [(&str, [f64; 4]); 7] = [
    ("EU", [-25.0, 34.0, 60.0, 72.6]), ("AS", [26.0, -11.0, 150.0, 78.0]), ("NA", [-168.0, 7.0, -52.0, 83.0]), ("AF", [-20.0, -36.0, 52.0, 38.0]),
    ("AN", [-180.0, -90.0, 180.0, -62.0]), ("SA", [-83.0, -56.0, -33.0, 13.5]), ("OC", [112.0, -48.0, 179.9, 0.0]),
];
const CONTINENT_NAMES: [(&str, &str); 7] = [
    ("EU", "europe|europa|европа|اروبا|欧洲|avrupa"),
    ("AS", "asie|asia|asien|азия|اسیا|亚洲|asya"),
    ("NA", "amerique du nord|north america|norteamerica|america del norte|america do norte|nordamerika|северная америка|امریکا الشمالیه|امریکای شمالی|北美洲|kuzey amerika"),
    ("AF", "afrique|africa|afrika|африка|افریقیا|افریقا|非洲"),
    ("AN", "antarctique|antarctica|antartida|antarktis|антарктида|جنوبگان|القاره القطبیه الجنوبیه|南极洲|antarktika"),
    ("SA", "amerique du sud|south america|sudamerica|america del sur|america do sul|sudamerika|южная америка|امریکا الجنوبیه|امریکای جنوبی|南美洲|guney amerika"),
    ("OC", "oceanie|oceania|ozeanien|океания|اوقیانوسیا|اقیانوسیه|大洋洲|okyanusya"),
];

fn continent(value: &str) -> Option<&'static str> {
    let key = fold(value);
    CONTINENT_NAMES.iter().find(|(_, all)| all.split('|').any(|n| n == key)).map(|(c, _)| *c)
}

// ── What a detail is ──

#[derive(Debug, Clone, Copy, PartialEq)]
enum What {
    Address,
    Coordinates,
    Quarter,
    District,
    City,
    Commune,
    Postal,
    Department,
    Region,
    Country,
    Continent,
    Zone,
    Ip,
    /// Any of them: « Lieu », or the title of a card of a place.
    Any,
}

fn what(name: &str) -> Option<What> {
    use What::*;
    Some(match fold(name).as_str() {
        "adresse" | "address" | "direccion" | "endereco" | "adres" | "адрес" | "عنوان" | "العنوان" | "ادرس" | "نشانی" | "地址" | "domicile" => Address,
        "coordonnees" | "coordinates" | "gps" | "coordenadas" | "koordinaten" | "koordinat" | "koordinatlar" | "координаты" | "احداثیات" | "مختصات" | "坐标" | "position" => Coordinates,
        "quartier" | "neighborhood" | "neighbourhood" | "barrio" | "bairro" | "viertel" | "stadtteil" => Quarter,
        "arrondissement" | "district" | "distrito" | "bezirk" => District,
        "ville" | "city" | "ciudad" | "cidade" | "stadt" | "город" | "مدینه" | "المدینه" | "شهر" | "sehir" | "城市" => City,
        "commune" | "municipalite" | "municipality" | "municipio" | "gemeinde" => Commune,
        "code postal" | "postal code" | "zip" | "zip code" | "codigo postal" | "postleitzahl" | "plz" | "cep" => Postal,
        "departement" | "department" | "departamento" => Department,
        "region" | "state" | "etat" | "province" | "estado" | "provincia" | "bundesland" | "canton" => Region,
        "pays" | "country" | "pais" | "land" | "страна" | "بلد" | "البلد" | "کشور" | "ulke" | "国家" => Country,
        "continent" | "continente" | "kontinent" => Continent,
        "fuseau horaire" | "time zone" | "timezone" | "zona horaria" | "fuso horario" | "zeitzone" => Zone,
        "adresse ip" | "ip" | "ipv4" | "ipv6" | "ip address" | "derniere ip" => Ip,
        "lieu" | "lieu de naissance" | "place" | "location" | "localisation" | "lugar" | "local" | "ort" | "место" | "مکان" | "المکان" | "yer" | "konum" | "地点" => Any,
        _ => return None,
    })
}

/// « 192.168.1.10 », « 2a01:e00::1 », with or without a port or a mask.
fn address_ip(value: &str) -> Option<String> {
    let v = value.trim();
    let v = v.split_once('/').map_or(v, |(a, _)| a);
    if let Ok(ip) = v.trim_matches(['[', ']']).parse::<std::net::IpAddr>() {
        return Some(ip.to_string());
    }
    v.parse::<std::net::SocketAddr>().ok().map(|s| s.ip().to_string())
}

/// « Paris 11e », « 11e arrondissement », « 11 »: which one, and the city when it is written.
fn arrondissement(value: &str) -> Option<(u32, Option<&'static str>)> {
    let key = fold(value);
    let mut words: Vec<&str> = key.split(' ').filter(|w| !matches!(*w, "arrondissement" | "arr" | "ardt" | "france")).collect();
    let city = ["Paris", "Lyon", "Marseille"].into_iter().find(|c| words.iter().any(|w| *w == fold(c)));
    words.retain(|w| city.is_none_or(|c| *w != fold(c)));
    let [one] = words.as_slice() else { return None };
    let digits: String = one.chars().take_while(char::is_ascii_digit).collect();
    let n: u32 = digits.parse().ok()?;
    matches!(&one[digits.len()..], "" | "e" | "er" | "eme" | "ere" | "ieme").then_some((n, city)).filter(|(n, _)| (1..=20).contains(n))
}

/// The middle of the arrondissements, from the first one.
const DISTRICTS: [(&str, &[(f64, f64)]); 3] = [
    ("Paris", &[
        (48.8626, 2.3363), (48.8683, 2.3428), (48.8629, 2.36), (48.8543, 2.3576), (48.8444, 2.3507), (48.8491, 2.3329), (48.8562, 2.3122), (48.8727, 2.3126), (48.8772, 2.3375), (48.8761, 2.3607),
        (48.859, 2.3801), (48.835, 2.4213), (48.8284, 2.3623), (48.8292, 2.3265), (48.8401, 2.2928), (48.8604, 2.262), (48.8873, 2.3068), (48.8926, 2.3482), (48.8871, 2.3848), (48.8635, 2.4012),
    ]),
    ("Lyon", &[(45.7676, 4.8345), (45.7542, 4.8309), (45.7612, 4.8518), (45.7751, 4.8271), (45.7611, 4.8268), (45.7679, 4.8506), (45.7453, 4.842), (45.7363, 4.8687), (45.7726, 4.8033)]),
    ("Marseille", &[
        (43.2999, 5.3841), (43.313, 5.363), (43.3115, 5.3806), (43.3065, 5.4007), (43.2926, 5.3985), (43.2869, 5.3809), (43.2808, 5.356), (43.25, 5.38), (43.237, 5.438), (43.276, 5.427),
        (43.287, 5.482), (43.306, 5.44), (43.347, 5.43), (43.345, 5.39), (43.358, 5.363), (43.368, 5.318),
    ]),
];

fn district(n: u32, city: &str) -> Option<(f64, f64)> {
    DISTRICTS.iter().find(|d| d.0 == city)?.1.get(n as usize - 1).copied()
}

fn beside(n: u32, city: &str) -> Vec<(f64, f64)> {
    let all = DISTRICTS.iter().find(|d| d.0 == city).map_or(&[][..], |d| d.1);
    all.iter().enumerate().filter(|(i, _)| *i + 1 != n as usize).map(|(_, p)| *p).collect()
}

/// « Paris → Lyon → Tokyo », « Paris -> Tokyo »
fn legs(value: &str) -> Option<Vec<String>> {
    if value.len() > 400 || value.contains("://") {
        return None;
    }
    let all: Vec<String> = value.replace("->", "→").replace(['➔', '➜', '⟶'], "→").split('→').map(|p| p.trim().to_string()).collect();
    (all.len() > 1 && all.iter().all(|p| !p.is_empty())).then_some(all)
}

fn km(a: (f64, f64), b: (f64, f64)) -> f64 {
    let side = (a.1 - b.1).abs().min(360.0 - (a.1 - b.1).abs()) * ((a.0 + b.0) / 2.0).to_radians().cos();
    (a.0 - b.0).hypot(side) * 111.32
}

/// The part of its country a point is in: that of the nearest city.
fn part_of(country: &str, lat: f64, lon: f64) -> Option<&'static Part> {
    let side = lat.to_radians().cos();
    let far = |p: &(f32, f32)| ((f64::from(p.0) - lon) * side).powi(2) + (f64::from(p.1) - lat).powi(2);
    let near = |p: &Part| p.points.iter().map(far).fold(f64::MAX, f64::min);
    areas().parts.iter().filter(|p| p.country == country).map(|p| (near(p), p)).min_by(|a, b| a.0.total_cmp(&b.0)).map(|(_, p)| p)
}

// ── Reading ──

/// What was read once, kept until all of the cards are done: the cities are looked for in one go.
#[derive(Default)]
struct Asked {
    cards: Vec<Item>,
}

impl Asked {
    /// A card of its own for a value, with what the rest of its card says.
    fn ask(&mut self, title: Option<&str>, fields: &[(&str, &str)]) -> Uuid {
        let id = Uuid::from_u128(self.cards.len() as u128 + 1);
        let fields = fields.iter().filter(|(_, v)| !v.trim().is_empty()).map(|(n, v)| Field::new(*n, *v)).collect();
        self.cards.push(Item {
            uuid: id,
            kind: crate::model::ItemKind::Entity,
            title: title.unwrap_or_default().to_string(),
            text: None,
            url: None,
            entity_type: title.map(|_| "lieu".to_string()),
            file: None,
            folder: None,
            tags: vec![],
            starred: false,
            source: None,
            date: None,
            place: None,
            color: None,
            url_at: None,
            photo: None,
            fields,
            created: Default::default(),
            added_by: String::new(),
            extra: Default::default(),
        });
        id
    }
}

/// What to do with what was asked.
struct Todo<'a> {
    card: &'a Card,
    field: Option<String>,
    value: String,
    what: What,
    /// The value itself, then the city of the card.
    spot: Uuid,
    town: Option<Uuid>,
    /// Of a trip: each place, and what was asked.
    stops: Vec<(String, Uuid)>,
}

/// What the details of cards can show, in this language. Each detail stands for itself; the city and the country of its card help to read it.
pub fn sights(cards: &[Card], lang: &str) -> Vec<Sight> {
    let mut asked = Asked::default();
    let mut todo = vec![];
    for card in cards {
        read(card, &mut asked, &mut todo);
    }
    if todo.is_empty() {
        return vec![];
    }
    let mut found: HashMap<Uuid, Spot> = HashMap::new();
    for s in spots(&asked.cards, lang) {
        if s.precision.is_some() {
            found.entry(s.item).or_insert(s);
        }
    }
    let known = facts(&found);
    todo.iter().filter_map(|t| make(t, &found, &known, column(lang))).collect()
}

fn read<'a>(card: &'a Card, asked: &mut Asked, todo: &mut Vec<Todo<'a>>) {
    let kind = card.kind.as_deref().map(str::to_lowercase).unwrap_or_default();
    // « Ville #2 » goes with « Pays #2 »
    let number = |name: &str| name.trim()[base(name.trim()).len()..].to_string();
    let said = |of: &[What], n: &str| {
        let f = card.fields.iter().find(|f| what(base(f.name.trim())).is_some_and(|w| of.contains(&w)) && number(&f.name) == n && fold(base(f.name.trim())) != "lieu de naissance");
        f.map(|f| f.value.as_str()).unwrap_or_default()
    };
    if matches!(kind.as_str(), "trajet" | "trip") {
        let named = |n: &str| card.fields.iter().find(|f| fold(&f.name) == n).map(|f| f.value.clone()).unwrap_or_default();
        let (from, to) = (named("depart"), named("arrivee"));
        let all = if from.trim().is_empty() || to.trim().is_empty() {
            legs(&card.title)
        } else {
            let between = [named("etapes"), named("etape"), named("escale")].join(";");
            let between = between.split([';', '→']).flat_map(|p| if named("etapes").contains([';', '→']) { vec![p] } else { p.split(',').collect() });
            Some(std::iter::once(from.clone()).chain(between.map(|p| p.trim().to_string()).filter(|p| !p.is_empty())).chain([to.clone()]).collect())
        };
        if let Some(all) = all {
            let stops = all.into_iter().map(|p| (p.clone(), asked.ask(Some(&p), &[]))).collect();
            todo.push(Todo { card, field: None, value: card.title.clone(), what: What::Any, spot: Uuid::nil(), town: None, stops });
        }
        return;
    }
    let mut add = |field: Option<String>, value: &str, w: What, n: &str| {
        let value = value.trim();
        if value.is_empty() || value.len() > 600 {
            return;
        }
        let birth = field.as_deref().is_some_and(|f| fold(base(f.trim())) == "lieu de naissance");
        let (city, country) = if birth || field.is_none() && w == What::Any { ("", "") } else { (said(&[What::City, What::Commune], n), said(&[What::Country], n)) };
        let country = if birth { "" } else if country.is_empty() { said(&[What::Country], n) } else { country };
        let todo_ = |spot, town| Todo { card, field: field.clone(), value: value.to_string(), what: w, spot, town, stops: vec![] };
        if matches!(w, What::Any | What::Address) {
            if let Some(all) = legs(value) {
                let stops = all.into_iter().map(|p| (p.clone(), asked.ask(Some(&p), &[]))).collect();
                todo.push(Todo { stops, ..todo_(Uuid::nil(), None) });
                return;
            }
        }
        let spot = match w {
            What::Address => asked.ask(None, &[("Adresse", value), ("Ville", city), ("Pays", country)]),
            What::Coordinates => asked.ask(None, &[("Coordonnées", value)]),
            What::City | What::Commune => asked.ask(None, &[("Ville", value), ("Pays", country)]),
            What::Country => asked.ask(None, &[("Pays", value)]),
            // « Le Marais, Paris »: the city is after the quarter
            What::Quarter | What::District => match value.split_once([',', '(']) {
                Some((_, rest)) => asked.ask(Some(rest.trim_end_matches(')')), &[("Pays", country)]),
                None => Uuid::nil(),
            },
            What::Any => asked.ask(Some(value), &[("Pays", country)]),
            _ => Uuid::nil(),
        };
        let second = w == What::Any && value.contains([',', '(']);
        let town = if second {
            value.split_once([',', '(']).map(|(_, rest)| asked.ask(Some(rest.trim_end_matches(')')), &[]))
        } else {
            (!city.is_empty()).then(|| asked.ask(None, &[("Ville", city), ("Pays", country)]))
        };
        todo.push(todo_(spot, town));
    };
    for f in &card.fields {
        let n = number(&f.name);
        match what(base(f.name.trim())) {
            Some(w) => add(Some(f.name.clone()), &f.value, w, &n),
            // whatever its name is, this can only be a trip or an address on the network
            None if legs(&f.value).is_some() => add(Some(f.name.clone()), &f.value, What::Any, &n),
            None if address_ip(&f.value).is_some() => add(Some(f.name.clone()), &f.value, What::Ip, &n),
            None => {}
        }
    }
    match kind.as_str() {
        "lieu" | "place" => add(None, &card.title, What::Any, ""),
        "ip" => add(None, &card.title, What::Ip, ""),
        _ => {}
    }
}

/// How many live in the cities that were found, and the region they are in.
fn facts(found: &HashMap<Uuid, Spot>) -> HashMap<(i64, i64), (u32, &'static str, &'static str)> {
    let key = |lat: f64, lon: f64| ((lat * 1000.0).round() as i64, (lon * 1000.0).round() as i64);
    let wanted: HashSet<_> = found.values().filter(|s| s.precision == Some(Precision::City)).filter_map(|s| Some(key(s.lat?, s.lon?))).collect();
    let mut out = HashMap::new();
    if wanted.is_empty() {
        return out;
    }
    for line in lands().cities.lines() {
        let mut c = line.splitn(6, '\t');
        let mut next = || c.next().unwrap_or("");
        let (country, region) = (next(), next());
        let (Ok(lat), Ok(lon)) = (next().parse(), next().parse()) else { continue };
        if wanted.contains(&key(lat, lon)) {
            out.entry(key(lat, lon)).or_insert((next().parse().unwrap_or(0), country, region));
        }
    }
    out
}

type Facts = HashMap<(i64, i64), (u32, &'static str, &'static str)>;

fn make(t: &Todo, found: &HashMap<Uuid, Spot>, known: &Facts, lang: usize) -> Option<Sight> {
    let l = lands();
    let country_name = |code: &str| l.countries.get(code).map(|c| c.names.shown(lang).to_string());
    let region_name = |country: &str, region: &str| {
        let key = l.regions.keys().find(|k| **k == (country, region))?;
        l.regions.get(key).map(|n: &Names| n.shown(lang).to_string())
    };
    let start = Sight { card: t.card.id.clone(), field: t.field.clone(), value: t.value.clone(), title: t.value.clone(), ..Default::default() };
    // what is around a point
    let placed = |mut s: Sight, country: &str, lat: f64, lon: f64| {
        s.lat = Some(lat);
        s.lon = Some(lon);
        s.country_name = country_name(country);
        s.country = Some(country.to_string());
        if let Some(p) = part_of(country, lat, lon) {
            s.zone = Some(p.zone.to_string());
            s.region_name = region_name(country, p.region);
            s.department = departments().find(|d| country == "FR" && d.0 == p.department).map(|d| d.1.to_string());
        }
        s
    };
    if !t.stops.is_empty() {
        let stops: Vec<Stop> = t.stops.iter().map(|(value, id)| {
            let s = found.get(id);
            let zone = s.and_then(|s| Some(part_of(s.country.as_deref()?, s.lat?, s.lon?)?.zone.to_string()));
            Stop {
                value: value.clone(),
                name: s.and_then(|s| s.city.clone().or_else(|| s.country_name.clone())).unwrap_or_else(|| value.clone()),
                lat: s.and_then(|s| s.lat),
                lon: s.and_then(|s| s.lon),
                country: s.and_then(|s| s.country.clone()),
                zone,
            }
        }).collect();
        // on a card of another kind, an arrow may join anything: only places make a trip
        let sure = matches!(t.card.kind.as_deref().map(str::to_lowercase).as_deref(), Some("trajet" | "trip"));
        if !sure && stops.iter().any(|s| s.lat.is_none()) {
            return None;
        }
        let title = [stops.first()?, stops.last()?].map(|s| s.name.clone()).join(" → ");
        return Some(Sight { kind: "trip", title, stops, ..start });
    }
    let town = t.town.and_then(|id| found.get(&id)).filter(|s| s.city.is_some());
    let spot = found.get(&t.spot);
    let of_spot = |s: &Spot, city: &'static str| -> Option<Sight> {
        let (lat, lon) = (s.lat?, s.lon?);
        let near = known.get(&((lat * 1000.0).round() as i64, (lon * 1000.0).round() as i64));
        let code = s.country.clone().unwrap_or_default();
        let base = Sight { city: s.city.clone(), ..start.clone() };
        Some(match s.precision? {
            Precision::Exact => {
                // without a word on the country, the one whose cities are the nearest
                let code = if code.is_empty() { nearest_country(lat, lon).unwrap_or_default().to_string() } else { code };
                Sight { kind: "coordinates", ..placed(base, &code, lat, lon) }
            }
            Precision::Country => Sight { kind: "country", title: country_name(&code)?, zone: None, region_name: None, department: None, city: None, ..placed(base, &code, lat, lon) },
            Precision::City => {
                let street = s.trouble == Some(Trouble::Street);
                let mut out = placed(base, &code, lat, lon);
                out.people = near.map(|n| n.0).filter(|n| *n > 0);
                if street {
                    Sight { kind: "address", part: s.part.clone(), around: s.around, people: None, ..out }
                } else {
                    Sight { kind: city, title: s.city.clone()?, ..out }
                }
            }
        })
    };
    let quarter = |name: &str, near: Option<&Spot>, sure: bool| -> Option<Sight> {
        let a = areas();
        let near = near.filter(|s| s.city.is_some());
        let at = near.and_then(|s| Some((s.lat?, s.lon?)));
        let list: Vec<&Quarter> = a.quarter_named.get(&fold(name)).into_iter().flatten().map(|n| &a.quarters[*n]).filter(|q| at.is_none_or(|p| km(p, (q.lat, q.lon)) < 30.0)).collect();
        let city = near.and_then(|s| s.city.clone());
        let title = match &city { Some(c) if !fold(name).contains(&fold(c)) => format!("{name}, {c}"), _ => name.to_string() };
        let out = Sight { kind: "quarter", city, title, ..start.clone() };
        if let Some(q) = list.first().filter(|_| at.is_some() || sure && list.len() == 1) {
            return Some(placed(out, q.country, q.lat, q.lon));
        }
        // its name may be on the map of the streets
        let (s, (lat, lon)) = (near?, at?);
        sure.then(|| Sight { part: Some(name.to_string()), around: Some(8.0), ..placed(out, s.country.as_deref().unwrap_or_default(), lat, lon) })
    };
    let districts = |value: &str, near: Option<&Spot>| -> Option<Sight> {
        let (n, city) = arrondissement(value)?;
        let said = near.and_then(|s| s.city.as_deref()).map(fold);
        let city = city.or_else(|| ["Paris", "Lyon", "Marseille"].into_iter().find(|c| said.as_deref() == Some(fold(c).as_str())))?;
        let q = district(n, city)?;
        let nth = if n == 1 { "1er".to_string() } else { format!("{n}e") };
        Some(placed(Sight { kind: "district", title: format!("{city} {nth}"), city: Some(city.to_string()), beside: beside(n, city), ..start.clone() }, "FR", q.0, q.1))
    };
    let region = |value: &str| -> Option<Sight> {
        let land = t.card.fields.iter().find(|f| what(base(f.name.trim())) == Some(What::Country)).and_then(|f| named(&f.value).land());
        let all: Vec<_> = named(value).regions.into_iter().filter(|r| land.is_none_or(|c| c == r.0)).collect();
        let [(country, code)] = all.as_slice() else { return None };
        let p = middle(|p| p.country == *country && p.region == *code)?;
        let out = Sight { zone: None, department: None, ..placed(start.clone(), country, p.0, p.1) };
        Some(Sight { kind: "region", key: Some(code.to_string()), region_name: None, ..out })
    };
    let depart = |value: &str| -> Option<Sight> {
        let (code, name, capital) = department(value)?;
        let p = middle(|p| p.country == "FR" && p.department == code)?;
        let out = Sight { zone: None, department: None, ..placed(start.clone(), "FR", p.0, p.1) };
        Some(Sight { kind: "department", title: format!("{name} ({code})"), key: Some(code.to_string()), city: Some(capital.to_string()), ..out })
    };
    let zone = |value: &str| -> Option<Sight> {
        let v = value.trim();
        let all = v.contains('/').then(|| areas().parts.iter().find(|p| p.zone.eq_ignore_ascii_case(v)).map(|p| p.zone)).flatten();
        let short = fold(v);
        let offset = short.starts_with("utc") || short.starts_with("gmt") || (2..=5).contains(&v.len()) && v.bytes().all(|b| b.is_ascii_uppercase());
        (all.is_some() || offset).then(|| Sight { kind: "zone", title: all.unwrap_or(v).to_string(), zone: all.map(str::to_string), ..start.clone() })
    };
    let land = |value: &str| continent(value).map(|c| Sight { kind: "continent", key: Some(c.to_string()), ..start.clone() });
    let first = || t.value.split([',', '(']).next().unwrap_or_default().trim().to_string();
    match t.what {
        What::Ip => {
            let ip = address_ip(&t.value)?;
            Some(Sight { kind: "ip", title: ip, ..start })
        }
        What::Address | What::Coordinates | What::City => of_spot(spot?, "city"),
        What::Commune => of_spot(spot?, "commune"),
        What::Country => of_spot(spot?, "city").filter(|s| s.kind == "country"),
        What::Continent => land(&t.value),
        What::Zone => zone(&t.value),
        What::Region => region(&t.value),
        What::Department => depart(&t.value),
        What::District => districts(&t.value, spot.or(town)).or_else(|| quarter(&first(), spot.or(town), true)),
        What::Quarter => districts(&t.value, spot.or(town)).or_else(|| quarter(&first(), spot.or(town), true)),
        What::Postal => {
            let v: String = t.value.chars().filter(|c| !c.is_whitespace()).collect();
            if v.len() != 5 || !v.bytes().all(|b| b.is_ascii_digit()) || town.is_some_and(|s| s.country.as_deref() != Some("FR")) {
                // elsewhere, only the city of the card says where it is
                return of_spot(town?, "postal").filter(|_| v.bytes().any(|b| b.is_ascii_digit())).map(|s| Sight { kind: "postal", title: v, people: None, ..s });
            }
            let code = match &v[..2] { "20" if v.as_str() < "20200" => "2A", "20" => "2B", c => c };
            let end: u32 = v[2..].parse().ok()?;
            let city = match code { "75" => Some("Paris"), "69" if (1..=9).contains(&end) => Some("Lyon"), "13" if (1..=16).contains(&end) => Some("Marseille"), _ => None };
            if let Some(q) = city.and_then(|c| (end > 0).then(|| district(end % 100, c)).flatten()) {
                return Some(placed(Sight { kind: "postal", title: v, city: city.map(str::to_string), beside: city.map(|c| beside(end % 100, c)).unwrap_or_default(), ..start.clone() }, "FR", q.0, q.1));
            }
            if let Some(s) = town {
                return of_spot(s, "postal").map(|s| Sight { kind: "postal", title: v, people: None, ..s });
            }
            depart(code).map(|s| Sight { kind: "postal", title: v.clone(), department: Some(s.title.clone()), city: None, ..s })
        }
        What::Any => {
            if let Some(s) = land(&t.value).or_else(|| zone(&t.value).filter(|z| z.zone.is_some())) {
                return Some(s);
            }
            if address_ip(&t.value).is_some() {
                return None;
            }
            if let Some(s) = districts(&t.value, town).filter(|_| t.value.chars().any(char::is_alphabetic)) {
                return Some(s);
            }
            if t.value.contains([',', '(']) {
                // « Le Marais, Paris »: the city is not the first thing that is written
                let same = |a: &Spot, b: &Spot| a.precision == Some(Precision::City) && a.trouble.is_none() && a.city == b.city;
                let inside = spot.zip(town).is_some_and(|(s, t)| same(s, t) && s.city.as_deref().map(fold) != Some(fold(&first())) && named(&first()).is_empty());
                if let Some(s) = quarter(&first(), town, inside && !first().chars().any(|c| c.is_numeric())) {
                    return Some(s);
                }
            }
            spot.and_then(|s| of_spot(s, "city")).or_else(|| depart(&t.value)).or_else(|| region(&t.value))
        }
    }
}

fn nearest_country(lat: f64, lon: f64) -> Option<&'static str> {
    let far = |p: &(f32, f32)| km((lat, lon), (f64::from(p.1), f64::from(p.0)));
    let all = areas().parts.iter().map(|p| (p.points.iter().map(far).fold(f64::MAX, f64::min), p.country));
    all.min_by(|a, b| a.0.total_cmp(&b.0)).filter(|(d, _)| *d < 400.0).map(|(_, c)| c)
}

/// The middle of the cities of some parts: latitude and longitude.
fn middle(those: impl Fn(&Part) -> bool) -> Option<(f64, f64)> {
    let all: Vec<_> = areas().parts.iter().filter(|p| those(p)).flat_map(|p| &p.points).collect();
    let of = |f: fn(&(f32, f32)) -> f32| all.iter().map(|p| f64::from(f(p))).sum::<f64>() / all.len() as f64;
    (!all.is_empty()).then(|| (of(|p| p.1), of(|p| p.0)))
}

// ── What is drawn ──

/// What to draw of a region, of a time zone…
#[derive(Debug, Clone, Default, Deserialize)]
pub struct Wanted {
    pub kind: String,
    #[serde(default)]
    pub country: Option<String>,
    #[serde(default)]
    pub key: Option<String>,
    /// The time zones that have the same hour.
    #[serde(default)]
    pub zones: Vec<String>,
}

/// The countries that are whole in it, those it cuts, and what to look at.
#[derive(Debug, Clone, Default, Serialize)]
pub struct Area {
    pub countries: Vec<&'static str>,
    pub cuts: Vec<Cut>,
    /// West, south, east, north.
    pub sight: [f64; 4],
}

/// The outline of a part of a country: only what is inside the country counts, as it may go over its border.
#[derive(Debug, Clone, Serialize)]
pub struct Cut {
    pub country: &'static str,
    /// Longitudes and latitudes, one after the other.
    pub rings: Vec<Vec<f64>>,
}

pub fn area(w: &Wanted) -> Option<Area> {
    let mut out = Area::default();
    let l = lands();
    let code = |c: &str| l.countries.get(c).map(|c| c.code);
    match w.kind.as_str() {
        "country" => out.countries.push(code(w.country.as_deref()?)?),
        "continent" => {
            let key = w.key.as_deref()?;
            out.countries = CONTINENTS.iter().find(|c| c.0 == key)?.1.split(' ').collect();
            out.sight = CONTINENT_BOXES.iter().find(|c| c.0 == key)?.1;
            return Some(out);
        }
        kind => {
            let country = w.country.as_deref().unwrap_or("FR");
            let key = w.key.as_deref().unwrap_or_default();
            let lit = |p: &Part| match kind {
                "region" => p.country == country && p.region == key,
                "department" | "postal" => p.country == "FR" && p.department == key,
                _ => w.zones.iter().any(|z| z == p.zone),
            };
            let mut of: HashMap<&'static str, (bool, bool)> = HashMap::new();
            for p in &areas().parts {
                let e = of.entry(p.country).or_default();
                if lit(p) { e.0 = true } else { e.1 = true }
            }
            let mut all: Vec<_> = of.into_iter().filter(|(_, (some, _))| *some).collect();
            all.sort_unstable();
            for (c, (_, others)) in all {
                if others { out.cuts.push(Cut { country: c, rings: cut(c, &lit) }) } else { out.countries.push(c) }
            }
            if out.countries.is_empty() && out.cuts.is_empty() {
                return None;
            }
        }
    }
    let mut boxes: Vec<[f64; 4]> = out.countries.iter().filter_map(|c| main_land(&outlines(c))).collect();
    boxes.extend(out.cuts.iter().filter_map(|c| {
        // the part of it that is in the country
        let land = outlines(c.country);
        let all: Vec<(f64, f64)> = c.rings.iter().flat_map(|r| r.chunks_exact(2).map(|p| (p[0], p[1]))).collect();
        let b = bounds(all.iter().copied())?;
        let step = ((b[2] - b[0]).max(b[3] - b[1]) / 60.0).max(0.01);
        let inside = (0..=61).flat_map(|i| (0..=61).map(move |j| (i, j))).map(|(i, j)| (b[0] + step * f64::from(i), b[1] + step * f64::from(j)));
        let rings: Vec<Vec<(f64, f64)>> = c.rings.iter().map(|r| r.chunks_exact(2).map(|p| (p[0], p[1])).collect()).collect();
        bounds(inside.filter(|p| within(&rings, *p) && within(&land, *p))).or(Some(b))
    }));
    // a time zone goes from a pole to the other: the lands with people are enough
    let one = boxes.iter().copied().reduce(|a, b| [a[0].min(b[0]), a[1].min(b[1]), a[2].max(b[2]), a[3].max(b[3])])?;
    out.sight = if w.kind == "zone" { [one[0], one[1].max(-56.0), one[2], one[3].min(74.0)] } else { one };
    Some(out)
}

fn bounds(all: impl Iterator<Item = (f64, f64)>) -> Option<[f64; 4]> {
    let b = all.fold([f64::MAX, f64::MAX, f64::MIN, f64::MIN], |b, p| [b[0].min(p.0), b[1].min(p.1), b[2].max(p.0), b[3].max(p.1)]);
    (b[0] <= b[2]).then_some(b)
}

/// The largest land of a country and those near it: not what it has on the other side of the Earth.
fn main_land(rings: &[Vec<(f64, f64)>]) -> Option<[f64; 4]> {
    let mut all: Vec<_> = rings.iter().filter_map(|r| bounds(r.iter().copied())).collect();
    let size = |b: &[f64; 4]| (b[2] - b[0]) * (b[3] - b[1]) * ((b[1] + b[3]) / 2.0).to_radians().cos();
    all.sort_by(|a, b| size(b).total_cmp(&size(a)));
    let first = *all.first()?;
    let reach = ((first[2] - first[0]).max(first[3] - first[1]) * 0.35).clamp(1.0, 8.0);
    Some(all[1..].iter().filter(|b| size(b) > size(&first) * 0.004).fold(first, |a, b| {
        let gap = (b[0] - a[2]).max(a[0] - b[2]).max(b[1] - a[3]).max(a[1] - b[3]);
        if gap < reach { [a[0].min(b[0]), a[1].min(b[1]), a[2].max(b[2]), a[3].max(b[3])] } else { a }
    }))
}

fn within(rings: &[Vec<(f64, f64)>], p: (f64, f64)) -> bool {
    let mut inside = false;
    for r in rings {
        for (a, b) in r.iter().zip(r.iter().cycle().skip(1)) {
            if (a.1 > p.1) != (b.1 > p.1) && p.0 < (b.0 - a.0) * (p.1 - a.1) / (b.1 - a.1) + a.0 {
                inside = !inside;
            }
        }
    }
    inside
}

/// The outline of the part of a country whose cities are lit: a place is in it when its nearest city is.
fn cut(country: &'static str, lit: &dyn Fn(&Part) -> bool) -> Vec<Vec<f64>> {
    let parts: Vec<&Part> = areas().parts.iter().filter(|p| p.country == country).collect();
    let all: Vec<(f64, f64, bool)> = parts.iter().flat_map(|p| {
        let on = lit(p);
        p.points.iter().map(move |q| (f64::from(q.0), f64::from(q.1), on))
    }).collect();
    let Some(near) = bounds(all.iter().filter(|p| p.2).map(|p| (p.0, p.1))) else { return vec![] };
    let wide = (near[2] - near[0]).max(near[3] - near[1]);
    let more = (wide * 0.35).clamp(0.3, 12.0);
    let b = [(near[0] - more).max(-180.0), (near[1] - more).max(-85.0), (near[2] + more).min(180.0), (near[3] + more).min(85.0)];
    let step = ((b[2] - b[0]).max(b[3] - b[1]) / 220.0).max(0.004);
    let (n, m) = (((b[2] - b[0]) / step).ceil() as usize + 3, ((b[3] - b[1]) / step).ceil() as usize + 3);
    let side = ((b[1] + b[3]) / 2.0).to_radians().cos().max(0.2);
    // the cities by squares, to look only at those around
    let bin = (wide / 18.0).max(0.05);
    let mut bins: HashMap<(i32, i32), Vec<(f64, f64, bool)>> = HashMap::new();
    let square = |x: f64, y: f64| ((x / bin).floor() as i32, (y / bin).floor() as i32);
    for p in &all {
        bins.entry(square(p.0, p.1)).or_default().push(*p);
    }
    let far = |x: f64, y: f64| {
        let (c, mut best) = (square(x, y), [f64::MAX; 2]);
        for ring in 0..64i32 {
            // nothing closer is left
            if best.iter().all(|d| *d < f64::from(ring - 1).max(0.0) * bin * side) {
                break;
            }
            for i in -ring..=ring {
                for j in -ring..=ring {
                    if i.abs().max(j.abs()) == ring {
                        for p in bins.get(&(c.0 + i, c.1 + j)).into_iter().flatten() {
                            let d = ((p.0 - x) * side).hypot(p.1 - y);
                            let k = usize::from(p.2);
                            best[k] = best[k].min(d);
                        }
                    }
                }
            }
        }
        // more than nothing: nearer to a city that is lit
        best[0].min(1e3) - best[1].min(1e3)
    };
    let mut field = vec![-1.0; n * m];
    for j in 1..m - 1 {
        for i in 1..n - 1 {
            field[j * n + i] = far(b[0] + (i as f64 - 1.0) * step, b[1] + (j as f64 - 1.0) * step);
        }
    }
    let rings = contours(&field, n, m);
    rings.into_iter().filter(|r| r.len() > 8).map(|r| r.into_iter().flat_map(|(x, y)| [((b[0] + (x - 1.0) * step) * 1000.0).round() / 1000.0, ((b[1] + (y - 1.0) * step) * 1000.0).round() / 1000.0]).collect()).collect()
}

/// The closed lines where a field goes over zero, in its squares.
fn contours(f: &[f64], n: usize, m: usize) -> Vec<Vec<(f64, f64)>> {
    let v = |i: usize, j: usize| f[j * n + i];
    // the sides of a square: north, east, south, west; each has one name, whichever square it is seen from
    let side = |i: usize, j: usize, e: u8| match e { 0 => (j * n + i) * 2, 2 => ((j + 1) * n + i) * 2, 3 => (j * n + i) * 2 + 1, _ => (j * n + i + 1) * 2 + 1 };
    let at = |i: usize, j: usize, e: u8| {
        let m = |a: f64, b: f64| if a == b { 0.5 } else { (a / (a - b)).clamp(0.0, 1.0) };
        let (x, y) = (i as f64, j as f64);
        match e {
            0 => (x + m(v(i, j), v(i + 1, j)), y),
            1 => (x + 1.0, y + m(v(i + 1, j), v(i + 1, j + 1))),
            2 => (x + m(v(i, j + 1), v(i + 1, j + 1)), y + 1.0),
            _ => (x, y + m(v(i, j), v(i, j + 1))),
        }
    };
    const TURNS: [&[(u8, u8)]; 16] = [&[], &[(3, 2)], &[(2, 1)], &[(3, 1)], &[(1, 0)], &[(3, 0), (1, 2)], &[(2, 0)], &[(3, 0)], &[(0, 3)], &[(0, 2)], &[(0, 1), (2, 3)], &[(0, 1)], &[(1, 3)], &[(1, 2)], &[(2, 3)], &[]];
    let (mut next, mut spot) = (std::collections::BTreeMap::new(), HashMap::new());
    for j in 0..m - 1 {
        for i in 0..n - 1 {
            let k = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)].iter().fold(0, |k, (i, j)| k * 2 + usize::from(v(*i, *j) > 0.0));
            for (a, z) in TURNS[k] {
                let (from, to) = (side(i, j, *a), side(i, j, *z));
                spot.insert(from, at(i, j, *a));
                spot.insert(to, at(i, j, *z));
                next.insert(from, to);
            }
        }
    }
    let mut rings = vec![];
    while let Some((&first, _)) = next.iter().next() {
        let (mut k, mut ring) = (first, vec![]);
        while let Some(to) = next.remove(&k) {
            ring.push(spot[&k]);
            k = to;
        }
        rings.push(ring);
    }
    rings
}

#[cfg(test)]
mod tests {
    use super::*;

    fn card(kind: &str, title: &str, fields: &[(&str, &str)]) -> Card {
        Card { id: title.into(), kind: Some(kind.into()), title: title.into(), fields: fields.iter().map(|(n, v)| Field::new(*n, *v)).collect() }
    }
    /// « kind:title » of each detail.
    fn told(c: Card) -> Vec<String> {
        sights(&[c], "fr").iter().map(|s| format!("{}:{}", s.kind, s.title)).collect()
    }
    fn one(field: &str, value: &str) -> String {
        told(card("personne", "Camille Martin", &[(field, value)])).join(" ")
    }

    #[test]
    fn each_kind_of_place_is_read() {
        for (field, value, want) in [
            ("Adresse", "24 rue de Rivoli, Paris", "address:24 rue de Rivoli, Paris"), ("Coordonnées", "48.8566, 2.3522", "coordinates:48.8566, 2.3522"),
            ("Quartier", "Bercy, Paris", "quarter:Bercy, Paris"), ("Quartier", "Le Marais, Paris", "quarter:Le Marais, Paris"),
            ("Arrondissement", "Paris 4e", "district:Paris 4e"), ("Arrondissement", "Lyon 1er arrondissement", "district:Lyon 1er"),
            ("Ville", "Grenoble", "city:Grenoble"), ("Commune", "Grenoble", "commune:Grenoble"), ("Code postal", "38000", "postal:38000"), ("Code postal", "75011", "postal:75011"),
            ("Département", "Isère", "department:Isère (38)"), ("Département", "38", "department:Isère (38)"), ("Région", "Bretagne", "region:Bretagne"),
            ("Pays", "Japon", "country:Japon"), ("Continent", "Europe", "continent:Europe"), ("Fuseau horaire", "Europe/Paris", "zone:Europe/Paris"), ("Fuseau horaire", "UTC+1", "zone:UTC+1"),
            ("Lieu", "Auvergne-Rhône-Alpes", "region:Auvergne-Rhône-Alpes"), ("Lieu de naissance", "Grenoble", "city:Grenoble"), ("Lieu", "France", "country:France"),
            ("Dernière IP", "194.2.0.20", "ip:194.2.0.20"), ("Serveur", "2a01:e00::1", "ip:2a01:e00::1"), ("Trajet", "Madrid → Tokyo", "trip:Madrid → Tokyo"), ("Note", "Paris -> Lyon -> Nice", "trip:Paris → Nice"),
            // what is not a place shows nothing
            ("Note", "Avant → après", ""), ("Employeur", "Paris", ""), ("Ville", "Xyzzyville", ""), ("Téléphone", "06 00 00 00 00", ""), ("Version", "1.2.3", ""), ("Fuseau horaire", "je ne sais pas", ""),
        ] {
            assert_eq!(one(field, value), want, "{field}: {value}");
        }
    }

    #[test]
    fn the_title_of_a_place_is_one_too() {
        let of = |t: &str| told(card("lieu", t, &[])).join(" ");
        for (title, want) in [("Le Marais, Paris", "quarter:Le Marais, Paris"), ("Grenoble, France", "city:Grenoble"), ("Lyon, Rhône", "city:Lyon"), ("Bercy, Paris", "quarter:Bercy, Paris"), ("Paris 11e", "district:Paris 11e"), ("Isère", "department:Isère (38)"), ("Afrique", "continent:Afrique"), ("Japon", "country:Japon")] {
            assert_eq!(of(title), want);
        }
        assert_eq!(told(card("lieu", "Le Marais", &[("Quartier", "Le Marais"), ("Ville", "Paris")])), ["quarter:Le Marais, Paris", "city:Paris"]);
        assert_eq!(told(card("personne", "Paris", &[])), Vec::<String>::new());
    }

    #[test]
    fn what_is_known_of_a_place_is_with_it() {
        let s = &sights(&[card("personne", "x", &[("Ville", "Grenoble")])], "fr")[0];
        assert_eq!((s.department.as_deref(), s.region_name.as_deref(), s.country_name.as_deref(), s.zone.as_deref()), (Some("Isère"), Some("Auvergne-Rhône-Alpes"), Some("France"), Some("Europe/Paris")));
        assert!(s.people.unwrap() > 100_000);
        let s = &sights(&[card("personne", "x", &[("Quartier", "Le Marais, Paris")])], "fr")[0];
        assert_eq!((s.part.as_deref(), s.city.as_deref()), (Some("Le Marais"), Some("Paris")));
    }

    #[test]
    fn a_trip_goes_by_its_stops() {
        let c = card("trajet", "x", &[("Départ", "Paris"), ("Arrivée", "Tokyo"), ("Étapes", "Helsinki")]);
        let s = &sights(&[c], "fr")[0];
        assert_eq!(s.stops.iter().map(|s| (s.name.as_str(), s.zone.as_deref().unwrap())).collect::<Vec<_>>(), [("Paris", "Europe/Paris"), ("Helsinki", "Europe/Helsinki"), ("Tokyo", "Asia/Tokyo")]);
        // a place Hush does not know is told, not left out
        let s = &sights(&[card("trajet", "x", &[("Départ", "Paris"), ("Arrivée", "Xyzzyville")])], "fr")[0];
        assert!(s.stops[1].lat.is_none() && s.title == "Paris → Xyzzyville");
    }

    #[test]
    fn an_area_is_around_its_cities() {
        let of = |kind: &str, country: &str, key: &str| area(&Wanted { kind: kind.into(), country: Some(country.into()), key: Some(key.into()), zones: vec![] }).unwrap();
        let inside = |a: &Area, lon: f64, lat: f64| a.cuts.iter().any(|c| within(&c.rings.iter().map(|r| r.chunks_exact(2).map(|p| (p[0], p[1])).collect()).collect::<Vec<_>>(), (lon, lat)));
        let isere = of("department", "FR", "38");
        assert!(inside(&isere, 5.72, 45.18) && !inside(&isere, 4.83, 45.76) && !inside(&isere, 5.92, 45.57));
        assert!(isere.sight[0] > 4.3 && isere.sight[2] < 6.8, "{:?}", isere.sight);
        let aura = of("region", "FR", "84");
        assert!(inside(&aura, 4.83, 45.76) && inside(&aura, 3.08, 45.78) && !inside(&aura, 5.37, 43.3));
        let france = of("country", "FR", "");
        assert!(france.countries == ["FR"] && france.sight[0] > -6.0 && france.sight[2] < 10.0 && france.sight[1] > 41.0, "{:?}", france.sight);
        let zone = area(&Wanted { kind: "zone".into(), zones: vec!["America/New_York".into()], ..Default::default() }).unwrap();
        assert!(inside(&zone, -74.0, 40.7) && !inside(&zone, -118.2, 34.0));
        assert!(area(&Wanted { kind: "zone".into(), zones: vec!["Rien".into()], ..Default::default() }).is_none());
    }
}
