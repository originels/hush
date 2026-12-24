//! The members of a project: who is in, the decisions they sign, the links that let others in, and the
//! changes sent by hand (VaultStore+Members.swift, on the Mac).

use std::collections::{BTreeMap, BTreeSet};

use hush_core::{long_fingerprint, Act, Role, Vault};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use super::{state, Session, R};

/// Something decided about a project's members. The core checks who may.
#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Decision {
    SetRole { key: String, role: Role },
    Exclude { key: String },
    /// As the second admin.
    Approve { decision: String },
    Leave,
    Transfer { key: String },
    SetTwoAdmins { on: bool },
    /// No key: nobody.
    SetSuccessor { key: Option<String>, days: u32 },
    Claim,
    /// The owner's answer to a claim.
    Alive,
    RevokeLink { id: String },
    /// After too many wrong passwords.
    UnlockLink { id: String },
    /// Out of the waiting room, into the project.
    Accept { link: String, key: String },
    Refuse { link: String, key: String },
    ClearAlerts,
}

/// The changes of a project, sent and taken in by hand.
#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Manual {
    Set { on: bool },
    Validate { message: String },
    Publish,
    /// Takes in what members sent.
    Accept,
}

impl Session {
    pub fn members(&self, inv: Uuid) -> R<Value> {
        self.signed()?;
        self.with(|v| page(v, inv))
    }

    pub fn decide(&self, inv: Uuid, what: Decision) -> R<Value> {
        self.signed()?;
        let opens = matches!(what, Decision::Accept { .. });
        let out = self.with(|v| {
            match what {
                Decision::SetRole { key, role } => drop(v.set_role(inv, &key, role)?),
                Decision::Exclude { key } => drop(v.exclude(inv, &key)?),
                Decision::Approve { decision } => drop(v.approve(inv, &decision)?),
                Decision::Leave => drop(v.leave(inv)?),
                Decision::Transfer { key } => drop(v.transfer(inv, &key)?),
                Decision::SetTwoAdmins { on } => drop(v.set_two_admins(inv, on)?),
                Decision::SetSuccessor { key, days } => drop(v.set_successor(inv, key.as_deref(), days)?),
                Decision::Claim => drop(v.claim(inv)?),
                Decision::Alive => drop(v.alive(inv)?),
                Decision::RevokeLink { id } => v.revoke_link(&id)?,
                Decision::UnlockLink { id } => v.unlock_link(&id)?,
                Decision::Accept { link, key } => v.accept_request(&link, &key)?,
                Decision::Refuse { link, key } => v.refuse_request(&link, &key)?,
                Decision::ClearAlerts => v.clear_alerts()?,
            }
            v.save()?;
            page(v, inv)
        })?;
        if opens {
            self.open_addresses()?;
        }
        Ok(out)
    }

    /// The picture a member shares. Empty: none.
    pub fn member_photo(&self, inv: Uuid, key: &str) -> R<Vec<u8>> {
        self.with(|v| Ok(v.member_photo(inv, key)?.unwrap_or_default()))
    }

    /// Gives the project as it is then, and how many conflicts came with what was taken in.
    pub fn manual(&self, inv: Uuid, what: Manual) -> R<Value> {
        self.signed()?;
        self.with(|v| {
            let mut conflicts = 0;
            match what {
                Manual::Set { on } => v.set_manual(inv, on)?,
                Manual::Validate { message } => drop(v.validate(inv, &message)?),
                Manual::Publish => drop(v.publish(inv)?),
                Manual::Accept => conflicts = v.accept_incoming(inv)?.iter().map(|r| r.conflicts).sum(),
            }
            v.save()?;
            let mut out = state(v, inv, true)?;
            out["came"] = json!(conflicts);
            Ok(out)
        })
    }
}

/// Who knocks, what went wrong at the links and how often they served: what changes while Tor is up.
pub(super) fn door(v: &Vault, inv: Uuid) -> Value {
    let alerts: Vec<_> = v.alerts().into_iter().filter(|a| a.investigation == inv).collect();
    json!({ "requests": v.requests(inv).iter().map(|r| json!({ "link": r.link, "key": r.key, "name": r.name, "at": r.at, "fingerprint": hush_core::fingerprint(&r.key) })).collect::<Vec<_>>(), "alerts": alerts, "links": v.links(inv) })
}

fn page(v: &mut Vault, inv: Uuid) -> R<Value> {
    let (view, decisions) = (v.members_view(inv)?, v.decision_log(inv)?);
    let mut keys: BTreeSet<&String> = view.members.iter().map(|m| &m.key).collect();
    for d in &decisions {
        keys.insert(&d.signer);
        if let Act::Admit { key, .. } | Act::SetRole { key, .. } | Act::Exclude { key } | Act::Transfer { key } | Act::Successor { key: Some(key), .. } = &d.act {
            keys.insert(key);
        }
    }
    // the characters shown after each name; the long form is compared out loud
    let prints: BTreeMap<_, _> = keys.into_iter().map(|k| (k, long_fingerprint(k))).collect();
    let onions: Vec<_> = v.investigation(inv)?.members.into_iter().filter(|m| m.onion.is_some()).map(|m| m.key).collect();
    let mut out = door(v, inv);
    out["view"] = json!(view);
    out["decisions"] = json!(decisions);
    out["prints"] = json!(prints);
    out["reachable"] = json!(onions);
    Ok(out)
}
