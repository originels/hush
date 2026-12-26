//! Exploration: someone connects a service with their own key, makes searches with it, and adds what it says as cards.
//!
//! Hush asks nothing by itself: a request leaves only when someone starts a search, for the address they wrote, with the
//! values they see on the screen. Through Tor unless they chose otherwise for that service, and never the other way
//! round. No error says an address or a key.

mod book;
mod cards;
mod read;
mod web;

use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, Mutex, MutexGuard};

use base64::Engine;
use book::{Book, KeyPlace, Search, Service};
use hush_core::Vault;
use hush_net::Net;
use serde_json::{json, Value};
use uuid::Uuid;

pub use cards::{set_photo, Take};
pub use web::{by_tor, door};

const ANSWER_MAX: u64 = 6 << 20;
const IMAGE_MAX: u64 = 15 << 20;
/// What is kept in memory of the images seen, before they are added or forgotten.
const SEEN_MAX: usize = 80 << 20;

#[derive(Debug)]
pub enum Fault {
    /// The address or the name of a service.
    Address,
    /// The end of the address of a search.
    Path,
    /// A box was left empty.
    Empty,
    /// It has no key yet.
    NoKey,
    Tor,
    Silent,
    /// The service does not take the key.
    Key,
    /// It turned the request down, by Tor.
    Refused,
    Limit,
    Unknown,
    Moved,
    Down(u16),
    Unreadable,
    Big,
    Gone,
    Core(hush_core::Error),
}

type R<T> = Result<T, Fault>;

impl From<hush_core::Error> for Fault {
    fn from(e: hush_core::Error) -> Self {
        Fault::Core(e)
    }
}

impl From<serde_json::Error> for Fault {
    fn from(e: serde_json::Error) -> Self {
        Fault::Core(e.into())
    }
}

impl Fault {
    pub fn code(&self) -> &'static str {
        match self {
            Fault::Address => "service_address",
            Fault::Path => "search_path",
            Fault::Empty => "empty_box",
            Fault::NoKey => "no_key",
            Fault::Tor => "no_tor",
            Fault::Silent => "silent",
            Fault::Key => "bad_key",
            Fault::Refused => "tor_refused",
            Fault::Limit => "limit",
            Fault::Unknown => "unknown",
            Fault::Moved => "moved_address",
            Fault::Down(_) => "down",
            Fault::Unreadable => "unreadable",
            Fault::Big => "answer_big",
            Fault::Gone => "not_found",
            Fault::Core(e) => e.code(),
        }
    }

    pub fn message(&self) -> String {
        match self {
            Fault::Address => "Vérifie le nom et l'adresse du service : elle commence par https://.",
            Fault::Path => "La suite du lien commence par / et contient au moins une case, par exemple {domaine}.",
            Fault::Empty => "Remplis toutes les cases.",
            Fault::NoKey => "Écris la clé de ce service.",
            Fault::Tor => "Tor ne répond pas. Rien n'a été envoyé.",
            Fault::Silent => "Le service ne répond pas.",
            Fault::Key => "Le service refuse ta clé. Vérifie la clé, et où elle va.",
            Fault::Refused => "Le service a refusé la demande. Il n'accepte peut-être pas Tor, ou pas ta clé.",
            Fault::Limit => "Tu as atteint la limite de ce service. Hush ne réessaie pas tout seul.",
            Fault::Unknown => "Le service ne connaît pas cette valeur, ou le lien n'est pas le bon.",
            Fault::Moved => "Le service renvoie vers une autre adresse. Hush ne la suit pas, pour ne pas y envoyer ta clé.",
            Fault::Down(_) => "Le service a répondu par une erreur.",
            Fault::Unreadable => "La réponse n'est pas en JSON : Hush ne sait pas la lire.",
            Fault::Big => "La réponse est trop grosse.",
            Fault::Gone => "Cette recherche n'existe plus.",
            Fault::Core(e) => return e.to_string(),
        }
        .into()
    }
}

/// What lasts as long as the vault is open.
#[derive(Default)]
pub struct Explorer {
    way: web::Way,
    images: Mutex<HashMap<String, Arc<Vec<u8>>>>,
}

fn hold<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

fn vault(v: &Mutex<Vault>) -> R<MutexGuard<'_, Vault>> {
    v.lock().map_err(|_| Fault::Core(hush_core::Error::Invalid("coffre indisponible".into())))
}

impl Explorer {
    /// `op`:
    /// - « book » → { services, plain }; « keep » { services } → the same, kept;
    /// - « try » { service, search, values } → { lists, list, first, roles, count }: a search being written;
    /// - « run » { inv, service, search, values, from } → { found };
    /// - « image » { service, url } → { data };
    /// - « add » { inv, service, picks, from, link, source } → what `cards::add` did;
    /// - « photo » { inv, item, photo } or { inv, item, path }: the picture of a card.
    pub fn answer(&self, v: &Mutex<Vault>, net: Option<Arc<Net>>, q: &Value) -> R<Value> {
        let inv = || -> R<Uuid> { Ok(serde_json::from_value(q["inv"].clone())?) };
        let from: Option<Uuid> = serde_json::from_value(q["from"].clone())?;
        Ok(match q["op"].as_str().unwrap_or_default() {
            "book" => {
                let v = vault(v)?;
                let mut out = Book::read(&v)?.shown();
                out["plain"] = v.is_plain().into();
                out
            }
            "keep" => {
                let v = vault(v)?;
                let book = Book::read(&v)?.take(serde_json::from_value(q.clone())?)?;
                book.write(&v)?;
                let mut out = book.shown();
                out["plain"] = v.is_plain().into();
                out
            }
            "try" => {
                let mut s: Service = serde_json::from_value(q["service"].clone())?;
                let search: Search = serde_json::from_value(q["search"].clone())?;
                Book::read(&*vault(v)?)?.fill_key(&mut s);
                let said = self.ask(net, &s, &search, &q["values"])?;
                let lists = read::lists(&said);
                let list = search.list.filter(|l| lists.iter().any(|o| o.0 == *l)).or_else(|| lists.first().map(|l| l.0.clone()));
                let all = read::records(&said, list.as_deref());
                // what the first one lacks, another may have
                let mut first: BTreeMap<String, String> = BTreeMap::new();
                for r in &all {
                    for (k, v) in r {
                        first.entry(k.clone()).or_insert_with(|| v.clone());
                    }
                }
                json!({ "lists": lists.iter().map(|(path, count)| json!({ "path": path, "count": count })).collect::<Vec<_>>(), "list": list, "roles": read::guess(&first), "first": first, "count": all.len() })
            }
            "run" => {
                let (s, search) = {
                    let book = Book::read(&*vault(v)?)?;
                    let s = book.services.into_iter().find(|s| q["service"] == s.id.as_str()).ok_or(Fault::Gone)?;
                    let search = s.searches.iter().find(|x| q["search"] == x.id.as_str()).cloned().ok_or(Fault::Gone)?;
                    (s, search)
                };
                let said = match self.ask(net, &s, &search, &q["values"]) {
                    // many services say « not found » when they know nothing of a value
                    Err(Fault::Unknown) => return Ok(json!({ "found": [], "unknown": true })),
                    other => other?,
                };
                let found = cards::found(&read::records(&said, search.list.as_deref()), &search);
                let same = cards::same(&mut *vault(v)?, inv()?, &found, from)?;
                json!({ "found": found.iter().zip(same).map(|(f, s)| { let mut f = json!(f); f["same"] = s; f }).collect::<Vec<_>>() })
            }
            "image" => {
                let bytes = self.image(net, self.tor(v, q)?, q["url"].as_str().unwrap_or_default())?;
                json!({ "data": base64::engine::general_purpose::STANDARD.encode(&*bytes) })
            }
            "add" => {
                let picks: Vec<Take> = serde_json::from_value(q["picks"].clone())?;
                let tor = self.tor(v, q)?;
                let (mut images, mut missing) = (HashMap::new(), 0);
                for url in picks.iter().flat_map(|p| p.found.images()) {
                    if images.contains_key(url) {
                        continue;
                    }
                    match self.image(net.clone(), tor, url) {
                        Ok(b) => drop(images.insert(url.to_string(), b)),
                        Err(_) => missing += 1,
                    }
                }
                let mut v = vault(v)?;
                let mut out = cards::add(&mut v, inv()?, picks, &images, from, q["link"].as_str().unwrap_or_default(), q["source"].as_str().unwrap_or_default())?;
                drop(v);
                hold(&self.images).clear();
                out["missing"] = missing.into();
                out
            }
            "photo" => {
                let mut v = vault(v)?;
                let item: Uuid = serde_json::from_value(q["item"].clone())?;
                set_photo(&mut v, inv()?, item, serde_json::from_value(q["photo"].clone())?, q["path"].as_str())?;
                v.save()?;
                Value::Null
            }
            _ => return Err(Fault::Core(hush_core::Error::Invalid("opération inconnue".into()))),
        })
    }

    pub fn close(&self) {
        self.way.close();
        hold(&self.images).clear();
    }

    fn tor(&self, v: &Mutex<Vault>, q: &Value) -> R<bool> {
        // a service that is gone: the careful way
        Ok(Book::read(&*vault(v)?)?.services.iter().find(|s| q["service"] == s.id.as_str()).is_none_or(|s| s.tor))
    }

    fn ask(&self, net: Option<Arc<Net>>, s: &Service, search: &Search, values: &Value) -> R<Value> {
        let base = s.base.trim().trim_end_matches('/');
        let home = book::origin(base).ok_or(Fault::Address)?;
        let names = book::boxes(&search.path).len() + if search.post { book::boxes(&search.body).len() } else { 0 };
        if !search.path.starts_with('/') || names == 0 {
            return Err(Fault::Path);
        }
        let values: BTreeMap<String, String> = serde_json::from_value(values.clone())?;
        let mut url = format!("{base}{}", book::fill(&search.path, &values, book::escape)?);
        url = url.split('#').next().unwrap_or_default().replace(' ', "%20");
        let mut heads: Vec<(String, String)> = s.heads.iter().map(|(a, b)| (a.trim().to_string(), b.trim().to_string())).filter(|h| !h.0.is_empty()).collect();
        if s.place != KeyPlace::None {
            let (key, field) = (s.key.as_deref().ok_or(Fault::NoKey)?, s.field.trim());
            if field.is_empty() {
                return Err(Fault::NoKey);
            }
            if s.place == KeyPlace::Url {
                url = format!("{url}{}{}={}", if url.contains('?') { '&' } else { '?' }, book::escape(field), book::escape(key));
            } else if field.eq_ignore_ascii_case("authorization") && !key.contains(' ') {
                heads.push((field.into(), format!("Bearer {key}")));
            } else {
                heads.push((field.into(), key.into()));
            }
        }
        if book::origin(&url).as_ref() != Some(&home) {
            return Err(Fault::Path);
        }
        let has = |heads: &[(String, String)], n: &str| heads.iter().find(|h| h.0.eq_ignore_ascii_case(n)).map(|h| h.1.to_lowercase());
        let body = if search.post {
            let form = has(&heads, "content-type").is_some_and(|t| t.contains("urlencoded"));
            if has(&heads, "content-type").is_none() {
                heads.push(("Content-Type".into(), "application/json".into()));
            }
            Some(book::fill(&search.body, &values, if form { book::escape } else { book::quoted })?)
        } else {
            None
        };
        if has(&heads, "accept").is_none() {
            heads.push(("Accept".into(), "application/json".into()));
        }
        // a redirection is never followed: the key would go along
        let agent = self.way.agent(net, s.tor, 0)?;
        let url = web_address(&url);
        let sent = match body {
            Some(b) => heads.iter().fold(agent.post(&url), |r, (k, v)| r.header(k, v)).send(b),
            None => heads.iter().fold(agent.get(&url), |r, (k, v)| r.header(k, v)).call(),
        };
        let mut r = sent.map_err(|_| Fault::Silent)?;
        let json = r.headers().get("content-type").and_then(|t| t.to_str().ok()).is_some_and(|t| t.contains("json"));
        match r.status().as_u16() {
            200..=299 => {}
            300..=399 => return Err(Fault::Moved),
            401 => return Err(Fault::Key),
            402 | 429 => return Err(Fault::Limit),
            403 if s.tor => return Err(if json && s.place != KeyPlace::None { Fault::Key } else { Fault::Refused }),
            403 => return Err(Fault::Key),
            404 => return Err(Fault::Unknown),
            n => return Err(Fault::Down(n)),
        }
        let text = r.body_mut().with_config().limit(ANSWER_MAX).read_to_string().map_err(|e| match e {
            ureq::Error::BodyExceedsLimit(_) => Fault::Big,
            _ => Fault::Silent,
        })?;
        if text.trim().is_empty() {
            return Ok(Value::Null);
        }
        serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|_| Fault::Unreadable)
    }

    /// An image an answer names, often on another site: neither the key nor the headers go there.
    fn image(&self, net: Option<Arc<Net>>, tor: bool, url: &str) -> R<Arc<Vec<u8>>> {
        if let Some(b) = hold(&self.images).get(url) {
            return Ok(b.clone());
        }
        book::origin(url).ok_or(Fault::Address)?;
        let mut r = self.way.agent(net, tor, 4)?.get(web_address(url)).call().map_err(|_| Fault::Silent)?;
        if !r.status().is_success() {
            return Err(Fault::Down(r.status().as_u16()));
        }
        let bytes = r.body_mut().with_config().limit(IMAGE_MAX).read_to_vec().map_err(|_| Fault::Big)?;
        cards::image_type(&bytes).ok_or(Fault::Unreadable)?;
        let bytes = Arc::new(bytes);
        let mut seen = hold(&self.images);
        if seen.values().map(|b| b.len()).sum::<usize>() + bytes.len() > SEEN_MAX {
            seen.clear();
        }
        seen.insert(url.into(), bytes.clone());
        Ok(bytes)
    }
}

/// In the tests everything is asked of this device, in clear.
fn web_address(url: &str) -> String {
    if cfg!(feature = "fake") { url.replacen("https://", "http://", 1) } else { url.into() }
}

#[cfg(all(test, feature = "fake"))]
mod tests;
