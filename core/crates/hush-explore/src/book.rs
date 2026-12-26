//! The services someone connected, and the searches they made with each. Kept beside the vault, sealed (`beside.rs`).

use std::collections::{BTreeMap, BTreeSet};

use hush_core::Vault;
use serde::{Deserialize, Serialize};

use crate::{Fault, R};

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Book {
    pub services: Vec<Service>,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum KeyPlace {
    #[default]
    Head,
    Url,
    None,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Service {
    pub id: String,
    pub name: String,
    /// « https://api.exemple.org », with the start of a path or not. The key goes there and nowhere else.
    pub base: String,
    pub place: KeyPlace,
    /// What the service calls its key.
    pub field: String,
    /// Written here only on its way in: the screen never gets it back.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key: Option<String>,
    pub tor: bool,
    /// More headers, as they are.
    pub heads: Vec<(String, String)>,
    pub searches: Vec<Search>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Search {
    pub id: String,
    pub name: String,
    pub icon: String,
    pub post: bool,
    /// What comes after the address of the service: « /v1/contacts?domaine={domaine} ».
    pub path: String,
    pub body: String,
    /// What the screen says of each {box}.
    pub boxes: BTreeMap<String, Box_>,
    /// The types of cards it is proposed on.
    pub on: Vec<String>,
    /// Where the results are in the answer: « data.items ». None: found alone.
    pub list: Option<String>,
    /// What each value becomes: « title », « photo », « image », « link », « lat », « lon », or « field: » and the name of a detail.
    pub roles: BTreeMap<String, String>,
    /// The type of the cards it makes. Empty: guessed from the title.
    pub kind: String,
    /// The word on the link.
    pub link: String,
    /// What is proposed first for a card that is already there: « merge », « new » or « skip ».
    pub dup: String,
    pub hidden: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Box_ {
    pub label: String,
    /// Written there beforehand.
    pub def: String,
}

/// « https://host[:port] » of an address, in lower case.
pub fn origin(url: &str) -> Option<String> {
    let rest = url.trim().strip_prefix("https://")?;
    let host = rest.split(['/', '?', '#']).next()?.to_lowercase();
    // a name before the host would send elsewhere than what is read
    let ok = !host.is_empty() && host.chars().all(|c| c.is_alphanumeric() || ".-:[]".contains(c)) && (host.contains('.') || host.starts_with('['));
    ok.then(|| format!("https://{host}"))
}

impl Service {
    pub fn host(&self) -> String {
        origin(&self.base).map(|o| o["https://".len()..].to_string()).unwrap_or_default()
    }

    fn check(&self) -> R<()> {
        if self.name.trim().is_empty() || origin(&self.base).is_none() || self.base.contains(['?', '#', '{', '}']) || self.base.contains(char::is_whitespace) {
            return Err(Fault::Address);
        }
        Ok(())
    }
}

impl Book {
    pub fn read(v: &Vault) -> R<Book> {
        Ok(match v.read_beside()? {
            Some(t) => serde_json::from_str(&t)?,
            None => Book::default(),
        })
    }

    /// Takes what the screen sends. A service without a `key` keeps the one it had, unless its address changed: a key is
    /// never sent to another place than the one it was written for.
    pub fn take(&self, mut new: Book) -> R<Book> {
        let mut seen = BTreeSet::new();
        for s in &mut new.services {
            s.check()?;
            if s.id.is_empty() || !seen.insert(s.id.clone()) {
                s.id = uuid::Uuid::new_v4().to_string();
                seen.insert(s.id.clone());
            }
            s.base = s.base.trim().trim_end_matches('/').into();
            self.fill_key(s);
            for q in &mut s.searches {
                if q.id.is_empty() || !seen.insert(q.id.clone()) {
                    q.id = uuid::Uuid::new_v4().to_string();
                }
            }
        }
        Ok(new)
    }

    pub fn fill_key(&self, s: &mut Service) {
        if s.place == KeyPlace::None {
            s.key = None;
        } else if s.key.is_none() {
            s.key = self.services.iter().find(|o| o.id == s.id && origin(&o.base) == origin(&s.base)).and_then(|o| o.key.clone());
        }
        s.key = s.key.take().map(|k| k.trim().to_string()).filter(|k| !k.is_empty());
    }

    pub fn write(&self, v: &Vault) -> R<()> {
        // a header someone adds is often a secret too
        let secret = self.services.iter().any(|s| s.key.is_some() || !s.heads.is_empty());
        Ok(v.write_beside(&serde_json::to_string(self)?, secret)?)
    }

    /// For the screen: whether each service has its key, never the key.
    pub fn shown(&self) -> serde_json::Value {
        let list: Vec<_> = self.services.iter().map(|s| {
            let mut v = serde_json::json!(Service { key: None, ..s.clone() });
            v["has_key"] = s.key.is_some().into();
            v["host"] = s.host().into();
            v
        }).collect();
        serde_json::json!({ "services": list })
    }
}

/// The names between braces, in order. A JSON body has braces of its own: only a name alone in them counts.
pub fn boxes(text: &str) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    pieces(text, |p| if let Piece::Box(n) = p { if !out.iter().any(|o| o == n) { out.push(n.into()) } });
    out
}

enum Piece<'a> {
    Text(&'a str),
    Box(&'a str),
}

fn pieces<'a>(text: &'a str, mut f: impl FnMut(Piece<'a>)) {
    let mut rest = text;
    while let Some(i) = rest.find('{') {
        let after = &rest[i + 1..];
        let n = after.find(|c: char| !(c.is_alphanumeric() || c == '_')).unwrap_or(after.len());
        if n > 0 && after[n..].starts_with('}') {
            f(Piece::Text(&rest[..i]));
            f(Piece::Box(&after[..n]));
            rest = &after[n + 1..];
        } else {
            f(Piece::Text(&rest[..i + 1]));
            rest = after;
        }
    }
    f(Piece::Text(rest));
}

/// `text` with each {box} replaced by its value, written as `how` says.
pub fn fill(text: &str, values: &BTreeMap<String, String>, how: impl Fn(&str) -> String) -> R<String> {
    let mut out = String::new();
    let mut empty = false;
    pieces(text, |p| match p {
        Piece::Text(t) => out.push_str(t),
        Piece::Box(n) => match values.get(n).map(|v| v.trim()).filter(|v| !v.is_empty()) {
            Some(v) => out.push_str(&how(v)),
            None => empty = true,
        },
    });
    if empty { Err(Fault::Empty) } else { Ok(out) }
}

/// For an address: whatever is written stays one value of it, and cannot add another.
pub fn escape(v: &str) -> String {
    v.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-._~@".contains(&b) { char::from(b).to_string() } else { format!("%{b:02X}") }).collect()
}

/// For a JSON body, inside quotes.
pub fn quoted(v: &str) -> String {
    let t = serde_json::Value::String(v.into()).to_string();
    t[1..t.len() - 1].into()
}
