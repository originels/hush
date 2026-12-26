//! The results of a search, and the cards they become once someone chose them.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;

use hush_core::{Field, ItemKind, Looked, NewItem, Vault};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use uuid::Uuid;

use crate::book::Search;
use crate::read;
use crate::R;

/// The details people look for first come first.
const FIRST: [&str; 8] = ["Nom complet", "E-mail", "Téléphone", "Adresse IP", "Adresse", "Ville", "Pays", "Date"];

/// A result, as the card it would make.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Found {
    pub title: String,
    pub kind: String,
    pub url: Option<String>,
    pub fields: Vec<Field>,
    /// The address of its picture.
    pub photo: Option<String>,
    pub images: Vec<String>,
}

impl Found {
    pub fn images(&self) -> impl Iterator<Item = &str> {
        self.photo.iter().chain(&self.images).map(String::as_str)
    }
}

/// A result someone chose. `into`: the card it completes; none: a new one.
#[derive(Debug, Deserialize)]
pub struct Take {
    pub found: Found,
    #[serde(default)]
    pub into: Option<Uuid>,
}

/// Adds a detail without losing any: another value of the same name is « Ville #2 ».
fn join(list: &mut Vec<Field>, name: &str, value: &str) {
    let (name, value) = (name.trim(), value.trim());
    let base = |n: &str| match n.rsplit_once(" #") {
        Some((b, i)) if i.parse::<u32>().is_ok() => b.to_lowercase(),
        _ => n.to_lowercase(),
    };
    if name.is_empty() || value.is_empty() || list.iter().any(|f| base(&f.name) == base(name) && f.value.eq_ignore_ascii_case(value)) {
        return;
    }
    let mut n = 1;
    let mut own = name.to_string();
    while list.iter().any(|f| f.name.to_lowercase() == own.to_lowercase()) {
        n += 1;
        own = format!("{name} #{n}");
    }
    list.push(Field::new(own, value));
}

pub fn found(records: &[BTreeMap<String, String>], s: &Search) -> Vec<Found> {
    let mut out: Vec<Found> = vec![];
    for r in records {
        let mut f = Found::default();
        let (mut lat, mut lon) = (None, None);
        for (k, v) in r {
            match s.roles.get(k).map(String::as_str).unwrap_or_default() {
                "" => {}
                "title" => f.title = v.lines().next().unwrap_or_default().chars().take(200).collect(),
                "photo" if read::is_link(v) && f.photo.is_none() => f.photo = Some(v.clone()),
                "photo" | "image" if read::is_link(v) => f.images.push(v.clone()),
                "link" if read::is_link(v) && f.url.is_none() => f.url = Some(v.clone()),
                "link" => join(&mut f.fields, "Site web", v),
                "lat" => lat = Some(v),
                "lon" => lon = Some(v),
                role => {
                    if let Some(name) = role.strip_prefix("field:") {
                        join(&mut f.fields, name, v);
                    }
                }
            }
        }
        if let (Some(a), Some(b)) = (lat, lon) {
            join(&mut f.fields, "Coordonnées", &format!("{a}, {b}"));
        }
        if f.title.trim().is_empty() {
            continue;
        }
        f.fields.sort_by_key(|d| FIRST.iter().position(|n| *n == d.name.split(" #").next().unwrap_or_default()).unwrap_or(FIRST.len()));
        f.kind = if s.kind.is_empty() { read::kind(&f.title).into() } else { s.kind.clone() };
        // the same thing said twice is one result
        match out.iter_mut().find(|o| o.title.to_lowercase() == f.title.to_lowercase()) {
            Some(o) => {
                f.fields.iter().for_each(|d| join(&mut o.fields, &d.name, &d.value));
                o.photo = o.photo.take().or(f.photo);
                o.url = o.url.take().or(f.url);
                f.images.into_iter().for_each(|i| if !o.images.contains(&i) { o.images.push(i) });
            }
            None => out.push(f),
        }
    }
    out
}

/// For each result, the card of this project that already is it: { item, title, photo }, or null.
/// `from`: the card the search started from, which others would hide.
pub fn same(v: &mut Vault, inv: Uuid, found: &[Found], from: Option<Uuid>) -> R<Vec<Value>> {
    let mut out = vec![];
    for f in found {
        let mut looked = vec![Looked { value: f.title.clone(), sure: true }];
        looked.extend(f.fields.iter().filter(|d| ["E-mail", "Téléphone"].contains(&d.name.as_str())).map(|d| Looked { value: d.value.clone(), sure: false }));
        let all: Vec<_> = v.same(inv, &looked, None)?.into_iter().filter(|s| s.project == inv && s.kind != ItemKind::Image && s.kind != ItemKind::File).collect();
        // one that goes by this title, before one that only mentions it
        let best = all.iter().filter(|s| s.field.is_none()).min_by_key(|s| Some(s.item) != from).or(all.iter().find(|s| Some(s.item) != from));
        out.push(match best {
            Some(s) => json!({ "item": s.item, "title": s.title, "photo": v.item(inv, s.item)?.photo }),
            None => Value::Null,
        });
    }
    Ok(out)
}

pub fn image_type(b: &[u8]) -> Option<(&'static str, &'static str)> {
    Some(match b {
        [0xFF, 0xD8, 0xFF, ..] => ("image/jpeg", "jpg"),
        [0x89, b'P', b'N', b'G', ..] => ("image/png", "png"),
        [b'G', b'I', b'F', b'8', ..] => ("image/gif", "gif"),
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => ("image/webp", "webp"),
        _ => return None,
    })
}

/// Puts an image on the page of files, not on the graph. One the project already has is not kept twice.
pub fn keep_image(v: &mut Vault, inv: Uuid, bytes: &[u8], name: &str, source: Option<&str>) -> hush_core::Result<Uuid> {
    let (mime, end) = image_type(bytes).ok_or_else(|| hush_core::Error::Invalid("photo illisible".into()))?;
    let print: String = hush_core::crypto::sha256(bytes).iter().map(|b| format!("{b:02x}")).collect();
    if let Some(i) = v.items(inv)?.into_iter().find(|i| i.file.as_ref().is_some_and(|f| f.sha256 == print)) {
        return Ok(i.uuid);
    }
    let last = name.split(['?', '#']).next().unwrap_or_default().rsplit(['/', '\\']).next().unwrap_or_default();
    let stem: String = last.rsplit_once('.').map_or(last, |(a, _)| a).chars().filter(|c| !c.is_control() && !"<>:\"|*".contains(*c)).take(80).collect();
    let name = format!("{}.{end}", if stem.trim_matches(['.', ' ']).is_empty() { "image" } else { stem.trim() });
    let u = v.add_file(inv, &name, mime, bytes, None)?;
    if let Some(s) = source.filter(|s| !s.is_empty()) {
        v.update_item(inv, u, |i| i.source = Some(s.into()))?;
    }
    // `hidden` too: what the versions before `aside` look at
    v.board_put(inv, vec![json!({ "id": format!("flags-{u}"), "type": "flags", "x": 0, "y": 0, "w": 0, "h": 0, "z": 0, "item": u, "flags": { "hidden": true, "aside": true } })])?;
    Ok(u)
}

/// `path`: an image of this device, kept with the files of the project too. Neither: back to its icon; the image stays where it is.
pub fn set_photo(v: &mut Vault, inv: Uuid, item: Uuid, photo: Option<Uuid>, path: Option<&str>) -> hush_core::Result<()> {
    let photo = match path {
        Some(p) if std::fs::metadata(p)?.len() > crate::IMAGE_MAX => return Err(hush_core::Error::Invalid("photo trop grosse".into())),
        Some(p) => Some(keep_image(v, inv, &std::fs::read(p)?, p, None)?),
        None => photo,
    };
    if let Some(p) = photo {
        if v.item(inv, p)?.kind != ItemKind::Image {
            return Err(hush_core::Error::Invalid("photo illisible".into()));
        }
    }
    v.update_item(inv, item, |i| i.photo = photo)
}

/// Where new cards go: a column to the right of the one they come from, then the next.
fn places(v: &mut Vault, inv: Uuid, from: Option<Uuid>, n: usize) -> hush_core::Result<Vec<(f64, f64)>> {
    const WIDE: f64 = 380.0;
    const HIGH: f64 = 300.0;
    let tree = v.investigation(inv)?;
    let mut taken: Vec<(f64, f64)> = tree.layout.iter().filter(|(u, _)| tree.items.contains_key(u)).map(|(_, p)| (p.x, p.y)).collect();
    let right = taken.iter().map(|p| p.0).fold(f64::MIN, f64::max);
    let (x, y) = from.and_then(|f| tree.layout.get(&f)).map_or(if taken.is_empty() { (-WIDE, 0.0) } else { (right, 0.0) }, |p| (p.x, p.y));
    let tall = (n.div_ceil(3)).clamp(3, 6) as i32;
    let mut out = vec![];
    for column in 1.. {
        for row in 0..tall {
            if out.len() == n {
                return Ok(out);
            }
            // around the middle: 0, 1, -1, 2, -2…
            let step = if row % 2 == 1 { (row + 1) / 2 } else { -row / 2 };
            let p = (x + WIDE * column as f64, y + HIGH * f64::from(step));
            if taken.iter().all(|t| (t.0 - p.0).abs() >= WIDE - 40.0 || (t.1 - p.1).abs() >= HIGH - 20.0) {
                taken.push(p);
                out.push(p);
            }
        }
    }
    Ok(out)
}

/// Adds the results chosen, in one version: undoing takes them all back.
/// → { added, completed, images, gone }
pub fn add(v: &mut Vault, inv: Uuid, picks: Vec<Take>, images: &HashMap<String, Arc<Vec<u8>>>, from: Option<Uuid>, link: &str, source: &str) -> R<Value> {
    // what was not saved yet is not a part of this
    v.save()?;
    let before = v.history(inv)?.first().map(|h| h.id);
    let from = from.filter(|f| v.item(inv, *f).is_ok());
    let mut spots = places(v, inv, from, picks.iter().filter(|p| p.into.is_none()).count())?.into_iter();
    let (mut added, mut completed, mut kept) = (vec![], vec![], vec![]);
    let mut done = || -> hush_core::Result<()> {
        for p in &picks {
            let f = &p.found;
            let mut pictures = vec![];
            for url in f.images() {
                if let Some(b) = images.get(url) {
                    let u = keep_image(v, inv, b, url, Some(source))?;
                    if !kept.contains(&u) {
                        kept.push(u);
                    }
                    pictures.push((url, u));
                }
            }
            let photo = pictures.iter().find(|(url, _)| f.photo.as_deref() == Some(url)).map(|p| p.1);
            let into = p.into.filter(|i| v.item(inv, *i).is_ok());
            if let Some(card) = into {
                v.update_item(inv, card, |i| {
                    f.fields.iter().for_each(|d| join(&mut i.fields, &d.name, &d.value));
                    match (&i.url, &f.url) {
                        (None, Some(u)) => i.url = Some(u.clone()),
                        (Some(a), Some(u)) if a != u => join(&mut i.fields, "Site web", u),
                        _ => {}
                    }
                    i.photo = i.photo.or(photo);
                    i.source = Some(match i.source.take().filter(|s| !s.is_empty()) {
                        Some(s) if s.contains(source) => s,
                        Some(s) => format!("{s} ; {source}"),
                        None => source.into(),
                    });
                })?;
                if !completed.contains(&card) {
                    completed.push(card);
                }
            } else {
                let mut n = NewItem::entity(if f.kind.is_empty() { "autre" } else { &f.kind }, f.title.trim());
                n.fields = f.fields.clone();
                n.url = f.url.clone();
                n.source = Some(source.into()).filter(|s: &String| !s.is_empty());
                n.photo = photo;
                let u = v.add_item(inv, n)?;
                let (x, y) = spots.next().unwrap_or_default();
                v.move_card(inv, u, x, y)?;
                if let Some(from) = from {
                    v.link(inv, from, u, link)?;
                }
                added.push(u);
            }
        }
        Ok(())
    };
    let done = done();
    // what was added before a fault is said, not lost
    v.save()?;
    done?;
    Ok(json!({ "added": added, "completed": completed, "images": kept, "before": before }))
}
