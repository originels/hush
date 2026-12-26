//! What an answer says: where its results are, the values of each, and what each value most likely is.

use std::collections::BTreeMap;

use hush_core::{read_date, Reading};
use serde_json::Value;

/// More results are not read: nobody chooses among them.
pub const MOST: usize = 200;
const VALUES: usize = 150;
const LONGEST: usize = 2000;

/// The name of what has none: a list of bare values.
pub const ALONE: &str = "valeur";

/// Every place of the answer that could hold the results, the most likely first. « » is the answer itself.
pub fn lists(v: &Value) -> Vec<(String, usize)> {
    fn look(v: &Value, at: &str, deep: usize, out: &mut Vec<(String, usize, usize, bool)>) {
        match v {
            Value::Array(a) => {
                if !a.is_empty() {
                    out.push((at.into(), a.len(), deep, a.iter().any(Value::is_object)));
                }
            }
            Value::Object(m) if deep < 5 => m.iter().for_each(|(k, v)| look(v, &if at.is_empty() { k.clone() } else { format!("{at}.{k}") }, deep + 1, out)),
            _ => {}
        }
    }
    let mut out = vec![];
    look(v, "", 0, &mut out);
    // the nearest to the top, whose results say several things, then the longest
    out.sort_by_key(|(_, n, deep, objects)| (!objects, *deep, usize::MAX - n));
    // an object that says much itself is one result, and its lists are parts of it
    let own = v.as_object().map_or(0, |m| m.values().filter(|v| !v.is_array() && !v.is_object() && !v.is_null()).count());
    let mut all: Vec<_> = out.iter().map(|(p, n, ..)| (p.clone(), *n)).collect();
    if v.is_object() {
        let first = own > 3 || !out.iter().any(|o| o.3);
        all.insert(if first { 0 } else { all.len() }, (String::new(), 1));
    }
    all
}

/// The results at a place, each as its values.
pub fn records(v: &Value, list: Option<&str>) -> Vec<BTreeMap<String, String>> {
    let guess;
    let path = match list {
        Some(p) => p,
        None => {
            guess = lists(v).into_iter().next().map(|l| l.0).unwrap_or_default();
            &guess
        }
    };
    let mut at = v;
    let mut rest = path;
    // a name may hold a dot itself: the longest that fits is taken
    while !rest.is_empty() {
        let Some(m) = at.as_object() else { return vec![] };
        let Some(k) = m.keys().filter(|k| rest == k.as_str() || rest.strip_prefix(k.as_str()).is_some_and(|r| r.starts_with('.'))).max_by_key(|k| k.len()) else { return vec![] };
        at = &m[k];
        rest = rest[k.len()..].strip_prefix('.').unwrap_or("");
    }
    let all: Vec<&Value> = match at {
        Value::Array(a) => a.iter().take(MOST).collect(),
        other => vec![other],
    };
    all.into_iter().map(values).filter(|r| !r.is_empty()).collect()
}

fn said(v: &Value) -> Option<String> {
    let t = match v {
        Value::String(s) => s.trim().to_string(),
        Value::Number(n) => n.to_string(),
        Value::Bool(b) => b.to_string(),
        _ => return None,
    };
    (!t.is_empty()).then(|| t.chars().filter(|c| !c.is_control() || *c == '\n').take(LONGEST).collect())
}

fn values(v: &Value) -> BTreeMap<String, String> {
    fn go(v: &Value, at: &str, deep: usize, out: &mut BTreeMap<String, String>) {
        let under = |k: &str| if at.is_empty() { k.to_string() } else { format!("{at}.{k}") };
        if out.len() >= VALUES {
            return;
        }
        match v {
            Value::Object(m) if deep < 5 => m.iter().for_each(|(k, v)| go(v, &under(k), deep + 1, out)),
            Value::Array(a) if a.iter().any(Value::is_object) => {
                // of a list inside a result, the first ones
                if deep < 5 {
                    a.iter().take(3).enumerate().for_each(|(i, v)| go(v, &under(&(i + 1).to_string()), deep + 1, out))
                }
            }
            Value::Array(a) => {
                let all: Vec<String> = a.iter().filter_map(said).take(50).collect();
                if !all.is_empty() {
                    out.insert(if at.is_empty() { ALONE.into() } else { at.into() }, all.join(", ").chars().take(LONGEST).collect());
                }
            }
            other => {
                if let Some(t) = said(other) {
                    out.insert(if at.is_empty() { ALONE.into() } else { at.into() }, t);
                }
            }
        }
    }
    let mut out = BTreeMap::new();
    go(v, "", 0, &mut out);
    out
}

pub fn is_mail(v: &str) -> bool {
    v.split_once('@').is_some_and(|(a, b)| !a.is_empty() && b.contains('.') && !b.contains('@')) && !v.contains([' ', '/', ','])
}

pub fn is_domain(v: &str) -> bool {
    let end = v.rsplit('.').next().unwrap_or("");
    v.contains('.') && !v.starts_with('.') && v.len() < 254 && end.len() > 1 && end.chars().all(char::is_alphabetic) && v.chars().all(|c| c.is_alphanumeric() || "-._".contains(c))
}

pub fn is_link(v: &str) -> bool {
    crate::book::origin(v).is_some() || v.strip_prefix("http://").is_some_and(|r| r.contains('.')) && !v.contains(' ')
}

/// The type of a card, by its title.
pub fn kind(title: &str) -> &'static str {
    if is_mail(title) {
        "e-mail"
    } else if hush_ip::parse(title).is_some() {
        "ip"
    } else if is_domain(title) {
        "domaine"
    } else if title.starts_with('+') && title.chars().filter(char::is_ascii_digit).count() > 7 && title.chars().all(|c| c.is_ascii_digit() || "+ ().-".contains(c)) {
        "téléphone"
    } else {
        "autre"
    }
}

fn is_date(v: &str) -> bool {
    v.len() >= 8 && v.chars().filter(char::is_ascii_digit).count() >= 6 && read_date("Date", v, Reading::default()).is_some_and(|m| m.day.is_some())
}

/// What each value of a result is taken for, before someone says better.
pub fn guess(r: &BTreeMap<String, String>) -> BTreeMap<String, String> {
    let mut out: BTreeMap<String, String> = BTreeMap::new();
    let mut spare = 0;
    for (k, v) in r {
        let name = k.rsplit('.').find(|p| p.parse::<u32>().is_err()).unwrap_or(k).to_lowercase();
        let words: Vec<&str> = name.split(|c: char| !c.is_alphanumeric()).collect();
        let is = |l: &[&str]| l.iter().any(|w| words.contains(w));
        let picture = is(&["photo", "avatar", "picture", "logo", "image", "thumbnail", "img", "screenshot"]);
        let role = if is_link(v) && picture {
            if is(&["photo", "avatar", "picture", "logo"]) { "photo" } else { "image" }.to_string()
        } else if is_mail(v) {
            "field:E-mail".into()
        } else if hush_ip::parse(v).is_some() {
            "field:Adresse IP".into()
        } else if is_link(v) {
            "link".into()
        } else if is(&["lat", "latitude"]) && v.parse::<f64>().is_ok() {
            "lat".into()
        } else if is(&["lon", "lng", "long", "longitude"]) && v.parse::<f64>().is_ok() {
            "lon".into()
        } else if is(&["id", "uuid", "hash", "etag"]) || v == "true" || v == "false" {
            String::new()
        } else if is(&["city", "ville", "town"]) {
            "field:Ville".into()
        } else if is(&["country", "pays"]) {
            "field:Pays".into()
        } else if is(&["address", "adresse", "street"]) {
            "field:Adresse".into()
        } else if is(&["phone", "tel", "telephone", "mobile"]) {
            "field:Téléphone".into()
        } else if is(&["name", "nom", "fullname"]) {
            "field:Nom complet".into()
        } else if is_date(v) {
            "field:Date".into()
        } else if spare < 8 && v.chars().count() <= 200 {
            spare += 1;
            format!("field:{}", pretty(k))
        } else {
            String::new()
        };
        out.insert(k.clone(), role);
    }
    let first = |f: &dyn Fn(&str, &str) -> bool| r.iter().find(|(k, v)| f(out[*k].as_str(), v)).map(|(k, _)| k.clone());
    let title = first(&|_, v| is_mail(v))
        .or_else(|| first(&|_, v| hush_ip::parse(v).is_some()))
        .or_else(|| first(&|_, v| is_domain(v)))
        .or_else(|| first(&|role, _| role == "field:Nom complet"))
        .or_else(|| first(&|role, _| role.starts_with("field:")))
        .or_else(|| r.keys().next().cloned());
    if let Some(k) = title {
        out.insert(k, "title".into());
    }
    out
}

/// « first_seen » as « First seen ».
pub fn pretty(k: &str) -> String {
    let t = k.replace(['_', '.'], " ");
    let mut c = t.chars();
    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
}
