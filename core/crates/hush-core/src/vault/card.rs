//! What a member shows of themselves in an investigation: their name now, and their picture if they
//! share it (docs/SYNC.md).
//!
//! It is not in the versions: a picture there would be copied in each of them and never forgotten.
//! Each member has one card per investigation, signed with their key there. It travels with every
//! sync session, once each side knows the other is in, and the newest replaces the one before: a
//! picture taken back is gone from the others at their next sync.

use std::collections::BTreeMap;

use base64::Engine;
use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::sign::verify_bytes;
use super::{Vault, B64};
use crate::crypto;
use crate::error::{Error, Result};
use crate::id::hex;
use crate::model::{kind, Extra};

/// The biggest picture sent or taken in, in bytes: the app makes them far smaller.
const MAX_PICTURE: usize = 128 << 10;
/// What the cards of one session may weigh; the rest comes from someone else, or next time.
const MAX_CARDS: usize = 900 << 10;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub(super) struct Card {
    /// The member's key in this investigation, hex.
    pub key: String,
    /// When they last changed their profile.
    pub at: DateTime<Utc>,
    pub name: String,
    /// A small JPEG, base64. None: no picture, or not shared.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub photo: Option<String>,
    pub sig: String,
    #[serde(flatten)]
    pub extra: Extra,
}

impl Card {
    fn message(&self, inv: Uuid) -> Result<Vec<u8>> {
        let photo = self.photo.as_ref().map(|p| hex(&crypto::sha256(p.as_bytes())));
        let said = serde_json::to_vec(&("hush-fiche-1", inv, &self.key, self.at.timestamp_micros(), &self.name, photo))?;
        Ok(crypto::sha256(&said).to_vec())
    }

    /// Signed by who it speaks of, and nothing in it but what a card holds.
    fn sound(&self, inv: Uuid, now: DateTime<Utc>) -> bool {
        let name = self.name.trim();
        // a date ahead of time would keep the next ones from replacing it
        !name.is_empty() && name.chars().count() <= 60 && self.at <= now + Duration::days(1)
            && self.photo.as_ref().is_none_or(|p| {
                p.len() <= MAX_PICTURE * 4 / 3 + 4 && B64.decode(p).is_ok_and(|b| b.len() <= MAX_PICTURE && is_jpeg(&b))
            })
            && self.message(inv).is_ok_and(|m| verify_bytes(&self.key, &m, &self.sig))
    }
}

fn is_jpeg(b: &[u8]) -> bool {
    b.starts_with(&[0xFF, 0xD8, 0xFF])
}

impl Vault {
    pub(super) fn cards(&mut self, inv: Uuid) -> Result<Vec<Card>> {
        let id = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.cards;
        // an unreadable card is no reason to lose the project: they come back with the next sync
        Ok(id.and_then(|id| self.get_json(id, kind::CARDS).ok()).unwrap_or_default())
    }

    fn store_cards(&mut self, inv: Uuid, cards: &Vec<Card>) -> Result<()> {
        let id = self.put_json(Some(inv), kind::CARDS, cards)?;
        self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.cards = Some(id);
        self.root_dirty = true;
        self.save()
    }

    /// Writes one's own card again if the profile changed since. `now`: even if its date says it did not.
    pub(super) fn refresh_card(&mut self, inv: Uuid, now: bool) -> Result<()> {
        self.ensure_identity()?;
        if self.my_role(inv)?.is_none() {
            return Ok(());
        }
        let Some(profile) = self.device.profile()? else { return Ok(()) };
        // a name for this project only: the same picture as elsewhere would say who it is
        let apart = self.persona(inv).is_some_and(|p| p.name.is_some());
        let name = self.signing_for(inv)?.0;
        let photo = profile.photo.filter(|p| !apart && B64.decode(p).is_ok_and(|b| b.len() <= MAX_PICTURE && is_jpeg(&b)));
        let key = self.key_for(inv).ok_or_else(|| Error::Invalid("pas d'identité".into()))?;
        let mut cards = self.cards(inv)?;
        let mut at = profile.at;
        if let Some(c) = cards.iter().find(|c| c.key == key) {
            if c.name == name && c.photo == photo {
                return Ok(());
            }
            if now || apart {
                at = Utc::now().max(c.at + Duration::milliseconds(1));
            } else if at <= c.at {
                // changed from another device since: that one is right
                return Ok(());
            }
        }
        let mut card = Card { key, at, name, photo, sig: String::new(), extra: Extra::new() };
        card.sig = self.sign_for(inv, &card.message(inv)?)?;
        cards.retain(|c| c.key != card.key);
        cards.push(card);
        self.store_cards(inv, &cards)
    }

    /// Which cards this vault has, so that the other side sends only newer ones.
    pub(super) fn known_cards(&mut self, inv: Uuid) -> Result<BTreeMap<String, DateTime<Utc>>> {
        Ok(self.cards(inv)?.into_iter().map(|c| (c.key, c.at)).collect())
    }

    /// The cards of the people who are in that the other side does not have, one's own first.
    pub(super) fn cards_since(&mut self, inv: Uuid, known: &BTreeMap<String, DateTime<Utc>>) -> Result<Vec<Card>> {
        self.refresh_card(inv, false)?;
        let (g, me) = (self.governance(inv)?, self.key_for(inv));
        let mut cards = self.cards(inv)?;
        cards.retain(|c| g.role(&c.key).is_some() && known.get(&c.key).is_none_or(|at| *at < c.at));
        cards.sort_by_key(|c| Some(&c.key) != me.as_ref());
        let mut room = MAX_CARDS;
        cards.retain(|c| {
            let size = c.photo.as_ref().map_or(0, String::len) + 512;
            let fits = size <= room;
            room -= if fits { size } else { 0 };
            fits
        });
        Ok(cards)
    }

    /// Takes in newer cards, of people who are in the investigation.
    pub(super) fn merge_cards(&mut self, inv: Uuid, theirs: Vec<Card>) -> Result<()> {
        if theirs.is_empty() || !self.root.investigations.contains_key(&inv) {
            return Ok(());
        }
        let g = self.governance(inv)?;
        let mut cards = self.cards(inv)?;
        let mut changed = false;
        for c in theirs {
            let newer = cards.iter().find(|x| x.key == c.key).is_none_or(|x| x.at < c.at);
            if newer && g.role(&c.key).is_some() && c.sound(inv, Utc::now()) {
                cards.retain(|x| x.key != c.key);
                cards.push(c);
                changed = true;
            }
        }
        if changed {
            // those who left or were excluded: nothing of them is kept here
            cards.retain(|c| g.role(&c.key).is_some());
            self.store_cards(inv, &cards)?;
        }
        Ok(())
    }

    /// The picture a member shares in this investigation (JPEG).
    pub fn member_photo(&mut self, inv: Uuid, key: &str) -> Result<Option<Vec<u8>>> {
        let photo = self.cards(inv)?.into_iter().find(|c| c.key == key).and_then(|c| c.photo);
        photo.map(|p| B64.decode(p).map_err(|_| Error::Corrupt("photo illisible".into()))).transpose()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::{Credentials, KdfParams};
    use crate::CreateOptions;

    #[test]
    fn a_card_that_is_not_theirs_is_refused() {
        let dir = tempfile::tempdir().unwrap();
        let options = CreateOptions { name: "c".into(), credentials: Some(Credentials::password("pw")), kdf: KdfParams::insecure_fast(), author: "renard".into() };
        let mut v = Vault::create(&dir.path().join("a.hush"), options).unwrap();
        v.set_photo(Some(&[0xFF, 0xD8, 0xFF, 1])).unwrap();
        let inv = v.create_investigation("Piste").unwrap();
        let known = BTreeMap::new();
        let mine = v.cards_since(inv, &known).unwrap().remove(0);
        assert!(mine.photo.is_some() && mine.sound(inv, Utc::now()));
        assert!(!mine.sound(Uuid::new_v4(), Utc::now()), "a card is for one investigation");

        let later = mine.at + Duration::seconds(5);
        let forged = Card { at: later, name: "autre".into(), ..mine.clone() };
        let picture = Card { at: later, photo: Some(B64.encode([0xFF, 0xD8, 0xFF, 2])), ..mine.clone() };
        v.merge_cards(inv, vec![forged, picture]).unwrap();
        assert_eq!(v.cards(inv).unwrap(), vec![mine.clone()]);

        let signed = |v: &Vault, mut c: Card| {
            c.sig = v.sign_for(inv, &c.message(inv).unwrap()).unwrap();
            c
        };
        let far = signed(&v, Card { at: Utc::now() + Duration::days(30), ..mine.clone() });
        let odd = signed(&v, Card { at: later, photo: Some(B64.encode(b"<svg/>")), ..mine.clone() });
        let big = signed(&v, Card { at: later, photo: Some(B64.encode([&[0xFF, 0xD8, 0xFF][..], &vec![0; 200 << 10]].concat())), ..mine.clone() });
        v.merge_cards(inv, vec![far, odd, big]).unwrap();
        assert_eq!(v.cards(inv).unwrap(), vec![mine.clone()]);
        // well signed, and newer
        let good = signed(&v, Card { at: later, name: "renard roux".into(), ..mine });
        v.merge_cards(inv, vec![good.clone()]).unwrap();
        assert_eq!(v.cards(inv).unwrap(), vec![good]);
    }
}
