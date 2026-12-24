//! What is about to be written, already on another card of the vault. It only tells: nothing is merged,
//! and nothing leaves the device.

use std::net::IpAddr;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::Vault;
use crate::error::Result;
use crate::model::{Item, ItemKind};

/// A value being typed. `sure`: it names someone or something whatever its shape, as a title or an alias do.
/// The others count only when their shape says so: two cards may well both say « France ».
#[derive(Debug, Clone, Deserialize)]
pub struct Looked {
    pub value: String,
    #[serde(default)]
    pub sure: bool,
}

/// A card that already has one of these values.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Same {
    pub project: Uuid,
    pub project_title: String,
    pub item: Uuid,
    pub kind: ItemKind,
    pub title: String,
    pub entity_type: Option<String>,
    /// The detail that has it. None: its title or its address.
    pub field: Option<String>,
}

/// One writing for the same thing, and whether its shape alone says what it is.
fn plain(value: &str) -> Option<(String, bool)> {
    let v = value.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase();
    if v.is_empty() {
        return None;
    }
    if let Ok(ip) = v.parse::<IpAddr>() {
        return Some((ip.to_string(), true));
    }
    if let Some(phone) = phone(&v) {
        return Some((phone, true));
    }
    if v.contains(' ') {
        return Some((v, false));
    }
    if let Some(name) = v.strip_prefix('@').filter(|n| !n.is_empty()) {
        return Some((name.into(), true));
    }
    let (scheme, rest) = match v.split_once("://") {
        Some((_, rest)) => (true, rest),
        None => (false, v.as_str()),
    };
    // the case of a path counts: two videos differ by it alone
    let whole = value.trim();
    let whole = whole.split_once("://").map_or(whole, |(_, rest)| rest);
    let host = rest.split(['/', '?', '#']).next().unwrap_or(rest);
    let path = whole.char_indices().find(|(_, c)| "/?#".contains(*c)).map_or("", |(i, _)| &whole[i..]);
    let bare = host.strip_prefix("www.").unwrap_or(host);
    let site = bare.contains('.') && !bare.contains('@') && bare.rsplit('.').next().is_some_and(|end| end.len() > 1 && end.chars().all(char::is_alphabetic));
    if scheme || site {
        return Some((format!("{bare}{}", path.trim_end_matches('/')), true));
    }
    let mail = v.split_once('@').is_some_and(|(who, at)| !who.is_empty() && at.contains('.'));
    Some((v, mail))
}

/// A phone number without what is only there to read it. A date or an amount is not one.
fn phone(v: &str) -> Option<String> {
    let v = v.replace("(0)", "");
    if !v.chars().all(|c| c.is_ascii_digit() || " +-.()\u{a0}".contains(c)) {
        return None;
    }
    let digits: String = v.chars().filter(char::is_ascii_digit).collect();
    let (abroad, digits) = match digits.strip_prefix("00") {
        Some(rest) if !v.starts_with('+') => (true, rest.to_string()),
        _ => (v.starts_with('+'), digits),
    };
    let known = abroad || digits.starts_with('0') || v.starts_with('(');
    (known && (9..=15).contains(&digits.len())).then(|| if abroad { format!("+{digits}") } else { digits })
}

/// Where a card has one of these. `Some(None)`: its title or its address.
fn place(item: &Item, looked: &[(String, bool)]) -> Option<Option<String>> {
    let has = |value: &str| plain(value).is_some_and(|(v, _)| looked.iter().any(|(l, _)| *l == v));
    if has(&item.title) || item.url.as_deref().is_some_and(has) {
        return Some(None);
    }
    item.fields.iter().find(|f| has(&f.value)).map(|f| Some(f.name.clone()))
}

impl Vault {
    /// The cards that already have one of these values: those of this project, then those of the others.
    /// `except`: the card being changed.
    pub fn same(&mut self, inv: Uuid, looked: &[Looked], except: Option<Uuid>) -> Result<Vec<Same>> {
        let looked: Vec<_> = looked.iter().filter_map(|l| plain(&l.value).filter(|(v, shaped)| (l.sure || *shaped) && v.chars().count() > 1)).collect();
        if looked.is_empty() {
            return Ok(vec![]);
        }
        let mut projects = self.investigations();
        projects.sort_by_key(|p| p.uuid != inv);
        let mut out = vec![];
        for p in projects {
            let items = match self.items(p.uuid) {
                Ok(items) => items,
                Err(e) if p.uuid == inv => return Err(e),
                // another project that cannot be read does not prevent from writing in this one
                Err(_) => continue,
            };
            for i in items.into_iter().filter(|i| Some(i.uuid) != except) {
                if let Some(field) = place(&i, &looked) {
                    out.push(Same { project: p.uuid, project_title: p.title.clone(), item: i.uuid, kind: i.kind, title: i.title, entity_type: i.entity_type, field });
                }
            }
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::plain;

    #[test]
    fn one_writing_for_the_same_thing() {
        for (a, b) in [
            ("Renard@Exemple.org ", "renard@exemple.org"),
            ("@renard", "@Renard"),
            ("+33 6 12 34 56 78", "0033612345678"),
            ("+33 (0)6 12 34 56 78", "+33.6.12.34.56.78"),
            ("06 12 34 56 78", "06-12-34-56-78"),
            ("https://www.exemple.org/", "exemple.org"),
            ("HTTP://Exemple.org/a", "exemple.org/a"),
            ("2001:DB8::1", "2001:db8:0:0:0:0:0:1"),
        ] {
            assert_eq!(plain(a), plain(b), "{a} / {b}");
            assert!(plain(a).unwrap().1, "{a}");
        }
        // an alias is the same with or without its sign
        assert_eq!(plain("@renard").unwrap().0, plain("Renard").unwrap().0);
    }

    #[test]
    fn what_only_looks_alike_stays_apart() {
        assert_ne!(plain("youtu.be/abC"), plain("youtu.be/abc"));
        assert_ne!(plain("192.168.1.1"), plain("192.168.11"));
        assert_ne!(plain("06 12 34 56 78"), plain("+33 6 12 34 56 78"));
        for value in ["France", "2019", "03.04.2021", "12 mars 2019", "0.5", "150 000", "renard"] {
            assert!(!plain(value).unwrap().1, "{value}");
        }
        assert_eq!(plain("  "), None);
    }
}
