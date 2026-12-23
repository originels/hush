//! What a newer version of Hush wrote and this one does not know (FORMAT.md §4.1).
//!
//! Each stored struct keeps the fields it does not know in `extra` and writes them back. This
//! module merges them, and gives the bytes a signature covers so that every version of Hush
//! computes the same ones, whether it knows a field or not.

use std::collections::BTreeSet;

use serde::Serialize;
use serde_json::{Map, Value};

use crate::error::Result;
use crate::model::Extra;

/// The usual three-way rule: keep what changed, ours when both changed.
pub(crate) fn pick3<T: PartialEq + Clone>(b: &T, o: &T, t: &T) -> T {
    if t != b && o == b {
        t.clone()
    } else {
        o.clone()
    }
}

/// Unknown fields, three ways, one by one. A removal counts as a change.
pub(crate) fn merge_extra(b: &Extra, o: &Extra, t: &Extra) -> Extra {
    merge_maps(b, o, t, |_, vo, _| vo.cloned())
}

/// The same for a whole investigation: when both sides changed a field that is a table (as the
/// drawing board is), its entries are merged one by one, each kept whole.
pub(crate) fn merge_tables(b: &Extra, o: &Extra, t: &Extra) -> Extra {
    merge_maps(b, o, t, |vb, vo, vt| match (vo, vt) {
        (Some(Value::Object(mo)), Some(Value::Object(mt))) => {
            let empty = Map::new();
            let mb = vb.and_then(Value::as_object).unwrap_or(&empty);
            Some(Value::Object(merge_extra(mb, mo, mt)))
        }
        _ => vo.cloned(),
    })
}

fn merge_maps(
    b: &Extra,
    o: &Extra,
    t: &Extra,
    both: impl Fn(Option<&Value>, Option<&Value>, Option<&Value>) -> Option<Value>,
) -> Extra {
    let keys: BTreeSet<&String> = b.keys().chain(o.keys()).chain(t.keys()).collect();
    let mut out = Extra::new();
    for k in keys {
        let (vb, vo, vt) = (b.get(k), o.get(k), t.get(k));
        let v = if vo != vt && vt != vb && vo != vb { both(vb, vo, vt) } else { pick3(&vb, &vo, &vt).cloned() };
        if let Some(v) = v {
            out.insert(k.clone(), v);
        }
    }
    out
}

// ── what a signature covers ──────────────────────────────────────────────────

/// The fields that existed when signatures were first computed over structs in their own order.
/// FROZEN: a field added later must not be listed here, even once a struct knows it.
pub(crate) enum Shape {
    /// Anything: never looked into.
    Any,
    Obj(&'static [(&'static str, &'static Shape)]),
    List(&'static Shape),
    /// A table whose keys are data (uuids).
    Table(&'static Shape),
}

use Shape::*;

const PLACE: Shape = Obj(&[("lat", &Any), ("lon", &Any), ("label", &Any)]);
const FIELD: Shape = Obj(&[("name", &Any), ("value", &Any)]);
const FILE: Shape = Obj(&[("id", &Any), ("name", &Any), ("mime", &Any), ("size", &Any), ("sha256", &Any)]);
const POINT: Shape = Obj(&[("x", &Any), ("y", &Any)]);
const LINK: Shape = Obj(&[("from", &Any), ("to", &Any), ("label", &Any)]);
const MEMBER: Shape = Obj(&[("name", &Any), ("key", &Any), ("since", &Any), ("onion", &Any)]);
const CONFLICT: Shape =
    Obj(&[("item", &Any), ("ours", &Any), ("theirs", &Any), ("theirs_author", &Any), ("fields", &Any)]);
const ACTION: Shape = Obj(&[("op", &Any), ("item", &Any), ("detail", &Any)]);

pub(crate) const ITEM: Shape = Obj(&[
    ("uuid", &Any),
    ("kind", &Any),
    ("title", &Any),
    ("text", &Any),
    ("url", &Any),
    ("entity_type", &Any),
    ("file", &FILE),
    ("folder", &Any),
    ("tags", &Any),
    ("starred", &Any),
    ("source", &Any),
    ("date", &Any),
    ("place", &PLACE),
    ("color", &Any),
    ("fields", &List(&FIELD)),
    ("created", &Any),
    ("added_by", &Any),
]);

pub(crate) const TREE: Shape = Obj(&[
    ("uuid", &Any),
    ("title", &Any),
    ("status", &Any),
    ("summary", &Any),
    ("tags", &Any),
    ("created", &Any),
    ("items", &Any),
    ("trash", &Any),
    ("links", &List(&LINK)),
    ("layout", &Table(&POINT)),
    ("board", &Any),
    ("conflicts", &List(&CONFLICT)),
    ("members", &List(&MEMBER)),
]);

const VERSION: &[&str] =
    &["investigation", "tree", "parents", "author", "date", "kind", "message", "actions", "digest", "signer", "signature"];

/// What is signed of a version. `newer` is not in the shape: with it, the sorted form is used.
pub(crate) const PAYLOAD: Shape = Obj(&[
    ("investigation", &Any),
    ("tree", &Any),
    ("parents", &Any),
    ("author", &Any),
    ("signer", &Any),
    ("date", &Any),
    ("kind", &Any),
    ("message", &Any),
    ("actions", &List(&ACTION)),
]);

fn fits(v: &Value, s: &Shape) -> bool {
    match (s, v) {
        (Obj(keys), Value::Object(m)) => {
            m.iter().all(|(k, v)| keys.iter().find(|(n, _)| n == k).is_some_and(|(_, s)| fits(v, s)))
        }
        (List(s), Value::Array(a)) => a.iter().all(|v| fits(v, s)),
        (Table(s), Value::Object(m)) => m.values().all(|v| fits(v, s)),
        _ => true,
    }
}

/// The bytes a digest is computed on. With only the first fields: the struct in its own order, as
/// always, so earlier signatures stay valid. With any later field, known here or not: keys sorted,
/// because a version of Hush that does not know a field cannot know its place.
pub(crate) fn signed_bytes<T: Serialize>(v: &T, shape: &Shape) -> Result<Vec<u8>> {
    let value = serde_json::to_value(v)?;
    if fits(&value, shape) {
        return Ok(serde_json::to_vec(v)?);
    }
    let mut out = b"hush-sorted-1\n".to_vec();
    // serde_json's maps are sorted (its `preserve_order` feature must stay off)
    out.extend(serde_json::to_vec(&value)?);
    Ok(out)
}

/// The fields of a version added after signatures, known here or not.
pub(crate) fn newer_fields(v: &crate::model::Version) -> Result<Extra> {
    Ok(match serde_json::to_value(v)? {
        Value::Object(m) => m.into_iter().filter(|(k, _)| !VERSION.contains(&k.as_str())).collect(),
        _ => Extra::new(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::*;
    use serde_json::json;

    #[test]
    fn a_table_changed_on_both_sides_is_merged_entry_by_entry() {
        let m = |v: Value| v.as_object().unwrap().clone();
        let b = m(json!({"zones": {"a": 1, "gone": 1}, "mode": "x"}));
        let o = m(json!({"zones": {"a": 1, "gone": 1, "ours": 2}, "mode": "y"}));
        let t = m(json!({"zones": {"a": 5, "theirs": 3}, "mode": "z", "new": true}));
        assert_eq!(
            Value::Object(merge_tables(&b, &o, &t)),
            json!({"zones": {"a": 5, "ours": 2, "theirs": 3}, "mode": "y", "new": true})
        );
    }

    /// Every field of today is in the frozen shapes: nothing that exists changes digest.
    #[test]
    fn todays_objects_keep_their_digest() {
        let id = "ab".repeat(32);
        let (u, now) = ("6f1c1a52-6f0b-4f43-9a51-0d5c2f3a7e10", "2026-12-23T07:00:00Z");
        let item: Item = serde_json::from_value(json!({
            "uuid": u, "kind": "file", "title": "t", "text": "x", "url": "u", "entity_type": "ip",
            "file": {"id": id, "name": "n", "mime": "m", "size": 3, "sha256": "s"}, "folder": u, "tags": ["a"],
            "starred": true, "source": "s", "date": now, "place": {"lat": 1.5, "lon": 2.0, "label": "l"},
            "color": "red", "fields": [{"name": "n", "value": "v"}], "created": now, "added_by": "r"
        }))
        .unwrap();
        assert_eq!(signed_bytes(&item, &ITEM).unwrap(), serde_json::to_vec(&item).unwrap());
        assert!(serde_json::to_string(&item).unwrap().starts_with("{\"uuid\""), "the struct's own order");
        let tree: Tree = serde_json::from_value(json!({
            "uuid": u, "title": "t", "status": "open", "summary": "s", "tags": [], "created": now,
            "items": {u: id}, "trash": {u: id}, "links": [{"from": u, "to": u, "label": "l"}],
            "layout": {u: {"x": 1.0, "y": 2.0}}, "board": {"e": {"id": "e", "whatever": [1]}},
            "conflicts": [{"item": u, "ours": id, "theirs": id, "theirs_author": "h", "fields": ["title"]}],
            "members": [{"name": "r", "key": "k", "since": now, "onion": "o"}]
        }))
        .unwrap();
        assert_eq!(signed_bytes(&tree, &TREE).unwrap(), serde_json::to_vec(&tree).unwrap());
    }

    /// A version that knows a field and one that does not sign the same bytes.
    #[test]
    fn knowing_a_field_does_not_change_what_is_signed() {
        #[derive(Serialize)]
        struct Newer {
            from: &'static str,
            weight: u8,
            to: &'static str,
            label: &'static str,
        }
        let u = "6f1c1a52-6f0b-4f43-9a51-0d5c2f3a7e10";
        let newer = Newer { from: u, weight: 3, to: u, label: "l" };
        let here: Link = serde_json::from_slice(&serde_json::to_vec(&newer).unwrap()).unwrap();
        assert_ne!(serde_json::to_vec(&here).unwrap(), serde_json::to_vec(&newer).unwrap());
        assert_eq!(signed_bytes(&here, &LINK).unwrap(), signed_bytes(&newer, &LINK).unwrap());
    }
}
