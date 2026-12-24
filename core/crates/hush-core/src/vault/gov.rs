//! Who may do what in an investigation (docs/PERMISSIONS.md).
//!
//! Every change of membership is a decision signed by the person who makes it: admitting someone,
//! changing a role, excluding, leaving, handing the investigation over… Each decision names the
//! decisions its author knew of (`prev`), as Git versions name their parents, so the order does not
//! rest on clocks. Every copy keeps all the decisions it has seen (they are merged by union) and
//! replays them in the same order: every copy then agrees on who is in, with which role.
//!
//! Replaying checks each decision against the state at that point: a decision its author had no
//! right to make changes nothing. An admin excluded or demoted while acting in parallel loses what
//! they did in parallel (the second pass), so going offline does not buy extra rights.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use chrono::{DateTime, Duration, Utc};
use serde::Serialize;
use uuid::Uuid;

use super::sign::{rekey_message, verify_bytes};
use super::Vault;
use crate::crypto;
use crate::error::{Error, Result};
use crate::id::{hex, Id};
use crate::model::*;

/// A claim by the successor takes effect this long after it is made, if the owner says nothing.
pub const CLAIM_DELAY_DAYS: i64 = 7;

/// The id of a decision: the SHA-256 of what it says, without its signature.
pub fn decision_id(d: &Decision) -> String {
    let mut v = serde_json::to_value(d).expect("a decision is always JSON");
    if let Some(o) = v.as_object_mut() {
        o.remove("sig");
    }
    let mut bytes = b"hush-decision-1\n".to_vec();
    bytes.extend(serde_json::to_vec(&v).expect("a decision is always JSON"));
    hex(&crypto::sha256(&bytes))
}

/// One person in the Members page.
/// The name a key last signed with, and when.
pub(super) type SignedName = (String, DateTime<Utc>);

#[derive(Debug, Clone, Serialize)]
pub struct MemberInfo {
    pub key: String,
    pub name: String,
    pub fingerprint: String,
    /// None for someone excluded or gone.
    pub role: Option<Role>,
    /// `in`, `excluded` or `left`.
    pub status: &'static str,
    pub me: bool,
    /// Which picture they share, if any: it changes with it. The picture is in [`Vault::member_photo`].
    pub photo: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct PendingInfo {
    pub decision: String,
    pub by: String,
    pub by_key: String,
    pub key: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct SuccessorInfo {
    pub key: String,
    pub name: String,
    pub days: u32,
}

/// The Members page of one investigation.
#[derive(Debug, Clone, Serialize)]
pub struct MembersView {
    pub my_key: Option<String>,
    pub my_role: Option<Role>,
    pub members: Vec<MemberInfo>,
    pub two_admins: bool,
    /// Exclusions waiting for a second admin.
    pub pending: Vec<PendingInfo>,
    pub successor: Option<SuccessorInfo>,
    pub claim: Option<Claim>,
    pub last_owner: Option<DateTime<Utc>>,
    pub implicit: bool,
    pub open: bool,
}

/// One decision, as the history of decisions shows it.
#[derive(Debug, Clone, Serialize)]
pub struct DecisionInfo {
    pub id: String,
    pub signer: String,
    pub signer_name: String,
    pub date: DateTime<Utc>,
    pub act: Act,
    /// `applied`, `pending` (waits for a second admin), `waiting` (follows one not received yet) or `rejected`.
    pub state: &'static str,
}

/// A claim by the successor, waiting for its delay.
#[derive(Debug, Clone, Serialize)]
pub struct Claim {
    pub decision: String,
    pub key: String,
    pub date: DateTime<Utc>,
    /// When it takes effect if the owner says nothing.
    pub effective: DateTime<Utc>,
}

/// An exclusion waiting for a second admin.
#[derive(Debug, Clone, Serialize)]
pub struct Pending {
    pub decision: String,
    pub by: String,
    pub key: String,
}

/// Who is in an investigation, with which role: the result of replaying its decisions.
#[derive(Debug, Clone, Default, Serialize)]
pub struct Gov {
    pub owner: Option<String>,
    /// Public key (hex) → role, for the people who are in now.
    pub roles: BTreeMap<String, Role>,
    /// Public key → name, as the decisions gave it.
    pub names: BTreeMap<String, String>,
    pub excluded: BTreeSet<String>,
    pub left: BTreeSet<String>,
    /// Old key → the key the same person signs with now (a face of its own per investigation).
    pub moved: BTreeMap<String, String>,
    /// Everyone who was ever allowed to write: their versions stay valid after they leave.
    pub ever_writers: BTreeSet<String>,
    /// Everyone who was ever allowed to rename the investigation or change its status.
    pub ever_admins: BTreeSet<String>,
    /// Excluding a writer needs two admins (or the owner).
    pub two_admins: bool,
    pub pending: Vec<Pending>,
    /// (key, days): who may claim the investigation if the owner disappears.
    pub successor: Option<(String, u32)>,
    pub claim: Option<Claim>,
    /// The owner's last decision.
    pub last_owner: Option<DateTime<Utc>>,
    /// Decisions that count, in the order they were replayed.
    pub applied: Vec<String>,
    /// Decisions that do not count: bad signature, backdated, made without the right, annulled.
    pub rejected: Vec<String>,
    /// Decisions waiting for one they follow, not received yet.
    pub waiting: Vec<String>,
    /// Decisions with a sound place in the log (applied or not): new decisions follow them.
    #[serde(skip)]
    pub(super) placed: Vec<String>,
    /// No first decision: the roles come from the history (investigations from before roles).
    pub implicit: bool,
    /// Nobody at all: an investigation from before signatures, nobody's rights are checked.
    pub open: bool,
}

impl Gov {
    pub fn role(&self, key: &str) -> Option<Role> {
        self.roles.get(key).copied()
    }

    /// Whether `key` may do what needs `need`.
    pub fn can(&self, key: Option<&str>, need: Role) -> bool {
        self.open || key.and_then(|k| self.role(k)).is_some_and(|r| r >= need)
    }

    /// The key someone signs with now, following their changes of key.
    pub fn current(&self, key: &str) -> String {
        let mut k = key.to_string();
        for _ in 0..64 {
            match self.moved.get(&k) {
                Some(n) => k = n.clone(),
                None => break,
            }
        }
        k
    }

    fn set(&mut self, key: &str, role: Role) {
        self.roles.insert(key.to_string(), role);
        self.excluded.remove(key);
        self.left.remove(key);
        if role >= Role::Writer {
            self.ever_writers.insert(key.to_string());
        }
        if role >= Role::Admin {
            self.ever_admins.insert(key.to_string());
        }
        if role == Role::Owner {
            self.owner = Some(key.to_string());
        }
    }

    fn remove(&mut self, key: &str) {
        self.roles.remove(key);
        if self.successor.as_ref().is_some_and(|(k, _)| k == key) {
            self.successor = None;
            self.claim = None;
        }
    }

    /// A claim whose delay has passed takes effect.
    fn settle_claim(&mut self, at: DateTime<Utc>) {
        let Some(c) = self.claim.clone() else { return };
        if at < c.effective || !self.roles.contains_key(&c.key) {
            return;
        }
        if let Some(old) = self.owner.clone() {
            self.roles.insert(old, Role::Admin);
        }
        self.set(&c.key, Role::Owner);
        self.claim = None;
        self.successor = None;
    }
}

/// Seats for an investigation that has no first decision: its first author owns it, the others write.
pub(super) fn implicit_seats(first_signer: Option<String>, members: &[Member]) -> Vec<Seat> {
    let owner = first_signer.or_else(|| members.first().map(|m| m.key.clone()));
    let mut seats = Vec::new();
    if let Some(o) = &owner {
        let name = members.iter().find(|m| &m.key == o).map(|m| m.name.clone()).unwrap_or_default();
        seats.push(Seat { key: o.clone(), name, role: Role::Owner });
    }
    for m in members {
        if Some(&m.key) != owner.as_ref() {
            seats.push(Seat { key: m.key.clone(), name: m.name.clone(), role: Role::Writer });
        }
    }
    seats
}

struct Log<'a> {
    by_id: HashMap<String, &'a Decision>,
    /// Ancestors of each placed decision (itself excluded).
    anc: HashMap<String, HashSet<String>>,
    placed: Vec<String>,
}

impl Log<'_> {
    fn knows(&self, a: &str, b: &str) -> bool {
        self.anc.get(a).is_some_and(|s| s.contains(b))
    }

    fn concurrent(&self, a: &str, b: &str) -> bool {
        a != b && !self.knows(a, b) && !self.knows(b, a)
    }
}

/// Replays the decisions of `inv`. `implicit` seats the people when there is no first decision.
pub fn replay(inv: Uuid, log: &[Decision], implicit: &[Seat], now: DateTime<Utc>) -> Gov {
    let mut rejected = Vec::new();
    // sound decisions: right investigation, right signature
    let mut by_id: HashMap<String, &Decision> = HashMap::new();
    for d in log {
        let id = decision_id(d);
        if d.investigation == inv && verify_bytes(&d.signer, id.as_bytes(), &d.sig) {
            by_id.insert(id, d);
        } else if !rejected.contains(&id) {
            rejected.push(id);
        }
    }
    // a decision is placed when everything it follows is placed and it is not dated before them
    let mut state: HashMap<String, u8> = HashMap::new(); // 1 placed, 2 waiting, 3 backdated
    let mut anc: HashMap<String, HashSet<String>> = HashMap::new();
    let mut ids: Vec<String> = by_id.keys().cloned().collect();
    ids.sort();
    for start in &ids {
        // iterative depth-first walk, parents first
        let mut stack = vec![(start.clone(), false)];
        while let Some((id, expanded)) = stack.pop() {
            if state.contains_key(&id) {
                continue;
            }
            let Some(d) = by_id.get(&id) else {
                state.insert(id, 2);
                continue;
            };
            if !expanded {
                stack.push((id.clone(), true));
                for p in &d.prev {
                    if !state.contains_key(p) {
                        stack.push((p.clone(), false));
                    }
                }
                continue;
            }
            let mut s = 1;
            let mut set = HashSet::new();
            for p in &d.prev {
                match state.get(p) {
                    Some(1) => {
                        if by_id[p].date > d.date {
                            s = 3;
                        }
                        set.insert(p.clone());
                        set.extend(anc[p].iter().cloned());
                    }
                    _ => s = s.max(2),
                }
            }
            if s == 1 {
                anc.insert(id.clone(), set);
            }
            state.insert(id, s);
        }
    }
    let mut waiting = Vec::new();
    let mut placed = Vec::new();
    for id in &ids {
        match state.get(id) {
            Some(1) => placed.push(id.clone()),
            Some(3) => rejected.push(id.clone()),
            _ => waiting.push(id.clone()),
        }
    }
    let log = Log { by_id, anc, placed };

    // first pass: who loses a right, and through which decision
    let (_, effects) = run(&log, implicit, &HashSet::new(), now);
    // second pass: what someone did in parallel with losing their right does not count
    let mut annulled = HashSet::new();
    for (x, key) in &effects {
        for y in &log.placed {
            if log.by_id[y].signer == *key && log.concurrent(x, y) {
                annulled.insert(y.clone());
            }
        }
    }
    let (mut gov, _) = run(&log, implicit, &annulled, now);
    gov.rejected.extend(rejected);
    gov.rejected.sort();
    gov.rejected.dedup();
    gov.waiting = waiting;
    gov.placed = log.placed.clone();
    gov
}

/// One replay, in topological order. Returns the state and the losses of rights.
fn run(log: &Log, implicit: &[Seat], annulled: &HashSet<String>, now: DateTime<Utc>) -> (Gov, Vec<(String, String)>) {
    let mut g = Gov::default();
    let has_genesis = log.placed.iter().any(|id| {
        let d = log.by_id[id];
        d.prev.is_empty() && matches!(&d.act, Act::Genesis { .. })
    });
    if !has_genesis {
        g.implicit = true;
        for s in implicit {
            g.names.insert(s.key.clone(), s.name.clone());
            g.set(&s.key, s.role);
        }
        g.open = g.roles.is_empty();
    }
    let mut effects = Vec::new();
    let mut children: HashMap<&str, Vec<&str>> = HashMap::new();
    let mut missing: HashMap<&str, usize> = HashMap::new();
    for id in &log.placed {
        let d = log.by_id[id];
        missing.insert(id, d.prev.len());
        for p in &d.prev {
            children.entry(p.as_str()).or_default().push(id);
        }
    }
    let mut ready: Vec<&str> = log.placed.iter().filter(|id| missing[id.as_str()] == 0).map(|s| s.as_str()).collect();
    while !ready.is_empty() {
        // the owner's decisions first, then the ones that take rights away, then by id
        let rank = |id: &str| {
            let d = log.by_id[id];
            let by_owner = g.owner.as_deref() == Some(d.signer.as_str());
            let takes = matches!(d.act, Act::Exclude { .. } | Act::SetRole { .. } | Act::Genesis { .. });
            (!by_owner, !takes, id.to_string())
        };
        let i = (0..ready.len()).min_by_key(|i| rank(ready[*i])).unwrap();
        let id = ready.swap_remove(i);
        let d = log.by_id[id];
        g.settle_claim(d.date);
        let was_owner = g.owner.as_deref() == Some(d.signer.as_str());
        let ok = !annulled.contains(id) && apply(&mut g, id, d, &mut effects);
        if ok {
            g.applied.push(id.to_string());
            if was_owner {
                g.last_owner = Some(g.last_owner.map_or(d.date, |l| l.max(d.date)));
                // the owner is there: a claim made before this decision falls
                if g.claim.as_ref().is_some_and(|c| !log.knows(&c.decision, id)) && !matches!(d.act, Act::Claim) {
                    g.claim = None;
                }
            }
        } else {
            g.rejected.push(id.to_string());
        }
        for c in children.get(id).into_iter().flatten() {
            let m = missing.get_mut(c).unwrap();
            *m -= 1;
            if *m == 0 {
                ready.push(c);
            }
        }
    }
    g.settle_claim(now);
    (g, effects)
}

/// Applies one decision if its signer had the right. Returns whether it counts.
fn apply(g: &mut Gov, id: &str, d: &Decision, effects: &mut Vec<(String, String)>) -> bool {
    let s = d.signer.as_str();
    let r = g.role(s);
    let is_owner = r == Some(Role::Owner);
    let is_admin = r.is_some_and(|r| r >= Role::Admin);
    match &d.act {
        Act::Genesis { members } => {
            let owners: Vec<&Seat> = members.iter().filter(|m| m.role == Role::Owner).collect();
            if g.owner.is_some() || !g.roles.is_empty() || !d.prev.is_empty() || owners.len() != 1 || owners[0].key != s {
                return false;
            }
            g.implicit = false;
            g.open = false;
            for m in members {
                g.names.insert(m.key.clone(), m.name.clone());
                g.set(&m.key, m.role);
            }
            true
        }
        Act::Admit { key, name, role, .. } => {
            let allowed = is_owner || (is_admin && *role < Role::Admin);
            if !allowed || *role == Role::Owner || g.roles.contains_key(key) {
                return false;
            }
            g.names.insert(key.clone(), name.clone());
            g.set(key, *role);
            true
        }
        Act::SetRole { key, role } => {
            let key = &g.current(key);
            let Some(t) = g.role(key) else { return false };
            let allowed = is_owner || (is_admin && t < Role::Admin && *role < Role::Admin);
            if !allowed || key == s || t == Role::Owner || *role == Role::Owner {
                return false;
            }
            if *role < t {
                effects.push((id.to_string(), key.clone()));
            }
            g.set(key, *role);
            true
        }
        Act::Exclude { key } => {
            let key = &g.current(key);
            let Some(t) = g.role(key) else { return false };
            let allowed = is_owner || (is_admin && t < Role::Admin);
            if !allowed || key == s || t == Role::Owner {
                return false;
            }
            if g.two_admins && t >= Role::Writer && !is_owner {
                g.pending.push(Pending { decision: id.to_string(), by: s.to_string(), key: key.clone() });
                return true;
            }
            exclude(g, id, key, effects);
            true
        }
        Act::Approve { decision } => {
            let Some(i) = g.pending.iter().position(|p| &p.decision == decision) else { return false };
            let mut p = g.pending[i].clone();
            p.key = g.current(&p.key);
            let t = g.role(&p.key);
            let allowed = is_owner || (is_admin && t.is_some_and(|t| t < Role::Admin));
            if !allowed || p.by == s || p.key == s {
                return false;
            }
            g.pending.remove(i);
            if t.is_some() {
                exclude(g, id, &p.key, effects);
            }
            true
        }
        Act::Leave => {
            if r.is_none() || is_owner {
                return false;
            }
            g.remove(s);
            g.left.insert(s.to_string());
            true
        }
        Act::Transfer { key } => {
            let key = &g.current(key);
            if !is_owner || key == s || !g.roles.contains_key(key) {
                return false;
            }
            g.roles.insert(s.to_string(), Role::Admin);
            g.set(key, Role::Owner);
            g.claim = None;
            if g.successor.as_ref().is_some_and(|(k, _)| k == key) {
                g.successor = None;
            }
            true
        }
        Act::Policy { two_admins } => {
            if !is_owner {
                return false;
            }
            g.two_admins = *two_admins;
            if !two_admins {
                // what was waiting for a second admin now goes through
                for p in std::mem::take(&mut g.pending) {
                    if g.roles.contains_key(&p.key) {
                        exclude(g, &p.decision, &p.key, effects);
                    }
                }
            }
            true
        }
        Act::Successor { key, days } => {
            if !is_owner || *days == 0 {
                return false;
            }
            let key = &key.as_ref().map(|k| g.current(k));
            match key {
                Some(k) if k == s || !g.roles.contains_key(k) => false,
                _ => {
                    g.successor = key.clone().map(|k| (k, *days));
                    g.claim = None;
                    true
                }
            }
        }
        Act::Alive => is_owner,
        Act::Rekey { new, proof } => {
            let Some(r) = r else { return false };
            if new == s || g.excluded.contains(new) || !verify_bytes(new, &rekey_message(d.investigation, s, new), proof) {
                return false;
            }
            let role = g.role(new).map_or(r, |x| x.max(r));
            g.roles.remove(s);
            if let Some(n) = g.names.get(s).cloned() {
                g.names.entry(new.clone()).or_insert(n);
            }
            g.moved.insert(s.to_string(), new.clone());
            if let Some((k, _)) = g.successor.as_mut().filter(|(k, _)| k == s) {
                *k = new.clone();
            }
            if let Some(c) = g.claim.as_mut().filter(|c| c.key == s) {
                c.key = new.clone();
            }
            for p in &mut g.pending {
                if p.by == s {
                    p.by = new.clone();
                }
            }
            g.set(new, role);
            true
        }
        Act::Claim => {
            let Some((k, days)) = g.successor.clone() else { return false };
            let silent_since = g.last_owner.is_none_or(|l| d.date >= l + Duration::days(days as i64));
            if k != s || g.claim.is_some() || !silent_since {
                return false;
            }
            g.claim = Some(Claim {
                decision: id.to_string(),
                key: k,
                date: d.date,
                effective: d.date + Duration::days(CLAIM_DELAY_DAYS),
            });
            true
        }
    }
}

fn exclude(g: &mut Gov, id: &str, key: &str, effects: &mut Vec<(String, String)>) {
    g.remove(key);
    g.excluded.insert(key.to_string());
    g.pending.retain(|p| p.key != key && p.by != key);
    effects.push((id.to_string(), key.to_string()));
}

// ── the vault's side ────────────────────────────────────────────────────────

impl Vault {
    /// The decisions this copy holds for an investigation.
    pub fn decisions(&mut self, inv: Uuid) -> Result<Vec<Decision>> {
        match self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.log {
            Some(id) => self.get_json(id, kind::LOG),
            None => Ok(vec![]),
        }
    }

    fn store_log(&mut self, inv: Uuid, log: &Vec<Decision>) -> Result<()> {
        let id = self.put_json(Some(inv), kind::LOG, log)?;
        let r = self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("projet".into()))?;
        r.log = Some(id);
        self.root_dirty = true;
        self.govs.remove(&inv);
        Ok(())
    }

    /// Adds decisions that came from another copy. Returns whether anything was new.
    pub(super) fn merge_log(&mut self, inv: Uuid, theirs: Vec<Decision>) -> Result<bool> {
        let mut log = self.decisions(inv)?;
        let known: HashSet<String> = log.iter().map(decision_id).collect();
        let mut changed = false;
        for d in theirs {
            // only what is signed and belongs here; the replay judges the rest
            let id = decision_id(&d);
            if d.investigation == inv && !known.contains(&id) && verify_bytes(&d.signer, id.as_bytes(), &d.sig) {
                log.push(d);
                changed = true;
            }
        }
        if changed {
            self.store_log(inv, &log)?;
        }
        Ok(changed)
    }

    /// The signer of the investigation's first version, and the members now.
    pub(super) fn implicit(&mut self, inv: Uuid) -> Result<Vec<Seat>> {
        let head = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.head;
        let mut cur: Id = head;
        loop {
            let v: Version = self.get_json(cur, kind::VERSION)?;
            match v.parents.first() {
                Some(p) => cur = *p,
                None => {
                    let tree: Tree = self.get_json(v.tree, kind::TREE)?;
                    let members = match self.work.get(&inv) {
                        Some(w) => w.tree.members.clone(),
                        None => {
                            let hv: Version = self.get_json(head, kind::VERSION)?;
                            self.get_json::<Tree>(hv.tree, kind::TREE)?.members
                        }
                    };
                    let mut all = tree.members;
                    all.extend(members);
                    let mut seen = HashSet::new();
                    all.retain(|m| seen.insert(m.key.clone()));
                    return Ok(implicit_seats(v.signer, &all));
                }
            }
        }
    }

    /// Who is in the investigation now, with which role.
    pub fn governance(&mut self, inv: Uuid) -> Result<Gov> {
        let log_id = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.log;
        if let Some((l, g)) = self.govs.get(&inv) {
            if *l == log_id {
                return Ok(g.clone());
            }
        }
        let g = self.governance_at(inv, self.now())?;
        self.govs.insert(inv, (log_id, g.clone()));
        Ok(g)
    }

    /// The same, as it will be at `now` (a successor's claim depends on the date).
    pub fn governance_at(&mut self, inv: Uuid, now: DateTime<Utc>) -> Result<Gov> {
        let log = self.decisions(inv)?;
        let has_genesis = log.iter().any(|d| matches!(d.act, Act::Genesis { .. }));
        let implicit = if has_genesis { vec![] } else { self.implicit(inv)? };
        Ok(replay(inv, &log, &implicit, now))
    }

    /// This vault's role in the investigation (None: not in it, or not anymore).
    pub fn my_role(&mut self, inv: Uuid) -> Result<Option<Role>> {
        let me = self.key_for(inv);
        let g = self.governance(inv)?;
        Ok(me.and_then(|k| g.role(&k)))
    }

    /// Refuses when this vault's role is below `need`.
    pub(super) fn require(&mut self, inv: Uuid, need: Role) -> Result<()> {
        self.ensure_identity()?;
        let me = self.key_for(inv);
        let g = self.governance(inv)?;
        if g.can(me.as_deref(), need) {
            return Ok(());
        }
        Err(Error::Refused(match me.and_then(|k| g.role(&k)) {
            None => "tu ne fais plus partie de ce projet".into(),
            Some(r) => format!("ton rôle ({}) ne permet pas de faire ça", r.label()),
        }))
    }

    /// Signs a decision, adds it to the log, and checks it counts. If it does not, nothing is kept.
    pub(super) fn decide(&mut self, inv: Uuid, act: Act) -> Result<String> {
        self.ensure_identity()?;
        // every decision but the change of key itself is signed with the investigation's own key
        if !matches!(act, Act::Rekey { .. }) {
            self.ensure_persona(inv)?;
        }
        let g = self.governance(inv)?;
        let log = self.decisions(inv)?;
        let by_id: HashMap<String, &Decision> = log.iter().map(|d| (decision_id(d), d)).collect();
        let followed: HashSet<&String> = g.placed.iter().flat_map(|id| by_id[id].prev.iter()).collect();
        let mut prev: Vec<String> = g.placed.iter().filter(|id| !followed.contains(id)).cloned().collect();
        prev.sort();
        let latest = prev.iter().map(|p| by_id[p].date).max();
        let mut d = Decision {
            investigation: inv,
            prev,
            signer: self.key_for(inv).unwrap(),
            date: latest.map_or(self.now(), |l| l.max(self.now())),
            act,
            sig: String::new(),
            raw_act: None,
            extra: Default::default(),
        };
        let id = decision_id(&d);
        d.sig = self.sign_for(inv, id.as_bytes())?;
        let mut new_log = log.clone();
        new_log.push(d);
        let has_genesis = new_log.iter().any(|d| matches!(d.act, Act::Genesis { .. }));
        let implicit = if has_genesis { vec![] } else { self.implicit(inv)? };
        let after = replay(inv, &new_log, &implicit, self.now());
        if !after.applied.contains(&id) {
            return Err(Error::Refused("tu n'as pas le droit de prendre cette décision".into()));
        }
        self.store_log(inv, &new_log)?;
        self.write_root()?;
        Ok(id)
    }

    // ── what the app and the command line show ─────────────────────────────

    /// The last name each member signed a version with: a decision only knows the name they came in
    /// with, and the list of members can be written by others.
    fn signed_names(&mut self, inv: Uuid) -> Result<HashMap<String, SignedName>> {
        let Some(head) = self.load(inv)?.head else { return Ok(HashMap::new()) };
        if let Some((h, names)) = self.signed_names.get(&inv) {
            if *h == head {
                return Ok(names.clone());
            }
        }
        let mut versions = Vec::new();
        for id in self.ancestors(head)? {
            let v: Version = self.get_json(id, crate::model::kind::VERSION)?;
            if let Some(signer) = v.signer {
                versions.push((v.date, id, signer, v.author));
            }
        }
        versions.sort_by(|a, b| (b.0, b.1).cmp(&(a.0, a.1)));
        let mut names = HashMap::new();
        for (date, id, signer, author) in versions {
            if !names.contains_key(&signer) && self.verify(id)? == super::Trust::Verified {
                names.insert(signer, (author, date));
            }
        }
        self.signed_names.insert(inv, (head, names.clone()));
        Ok(names)
    }

    /// The rules, with everyone's present name.
    fn named(&mut self, inv: Uuid) -> Result<Gov> {
        let mut g = self.governance(inv)?;
        let mut signed = self.signed_names(inv)?;
        // a name changed since the last version they wrote
        for c in self.cards(inv)? {
            if signed.get(&c.key).is_none_or(|(_, date)| *date <= c.at) {
                signed.insert(c.key, (c.name, c.at));
            }
        }
        // a key left behind first, so that the one used now has the last word
        for last in [false, true] {
            for (key, (name, _)) in &signed {
                let now = g.current(key);
                if (now == *key) == last {
                    g.names.insert(now, name.clone());
                    g.names.insert(key.clone(), name.clone());
                }
            }
        }
        // one's own, even before writing with it
        if let Ok((name, _)) = self.signing_for(inv) {
            if let Some(key) = self.key_for(inv) {
                g.names.insert(key, name);
            }
        }
        Ok(g)
    }

    fn name_of(&mut self, inv: Uuid, g: &Gov, key: &str) -> String {
        if let Some(n) = g.names.get(key).filter(|n| !n.is_empty()) {
            return n.clone();
        }
        // a key someone moved away from, or one only the versions name
        if let Some((old, _)) = g.moved.iter().find(|(_, new)| *new == key) {
            if let Some(n) = g.names.get(old).filter(|n| !n.is_empty()) {
                return n.clone();
            }
        }
        let tree = self.work.get(&inv).map(|w| w.tree.members.clone()).unwrap_or_default();
        tree.into_iter().find(|m| m.key == key || g.current(&m.key) == key).map(|m| m.name).unwrap_or_else(|| super::fingerprint(key))
    }

    /// Who is in an investigation, who was, and its rules, as the Members page shows them.
    pub fn members_view(&mut self, inv: Uuid) -> Result<MembersView> {
        self.load(inv)?;
        let g = self.named(inv)?;
        let me = self.key_for(inv);
        let photos: HashMap<String, String> = self
            .cards(inv)?
            .into_iter()
            .filter_map(|c| Some((c.key, hex(&crate::crypto::sha256(c.photo?.as_bytes())[..8]))))
            .collect();
        let mut members = Vec::new();
        let seats = g.roles.iter().map(|(k, r)| (k.clone(), Some(*r), "in"));
        let gone = g.excluded.iter().map(|k| (k.clone(), None, "excluded")).chain(g.left.iter().map(|k| (k.clone(), None, "left")));
        for (key, role, status) in seats.chain(gone).collect::<Vec<_>>() {
            // one's own name is the profile's, even before a version says so to the others
            let name = match self.signing_for(inv) {
                Ok((name, _)) if Some(&key) == me.as_ref() => name,
                _ => self.name_of(inv, &g, &key),
            };
            members.push(MemberInfo { fingerprint: super::fingerprint(&key), me: Some(&key) == me.as_ref(), photo: photos.get(&key).filter(|_| status == "in").cloned(), key, name, role, status });
        }
        // the owner first, then by role, then by name
        members.sort_by(|a, b| b.role.cmp(&a.role).then(a.status.cmp(b.status)).then(a.name.to_lowercase().cmp(&b.name.to_lowercase())));
        let mut pending = Vec::new();
        for p in &g.pending {
            pending.push(PendingInfo { decision: p.decision.clone(), by: self.name_of(inv, &g, &p.by), by_key: p.by.clone(), key: p.key.clone(), name: self.name_of(inv, &g, &p.key) });
        }
        let successor = g.successor.as_ref().map(|(k, days)| SuccessorInfo { key: k.clone(), name: self.name_of(inv, &g, k), days: *days });
        Ok(MembersView {
            my_role: me.as_deref().and_then(|k| g.role(k)),
            my_key: me,
            members,
            two_admins: g.two_admins,
            pending,
            successor,
            claim: g.claim.clone(),
            last_owner: g.last_owner,
            implicit: g.implicit,
            open: g.open,
        })
    }

    /// Every decision, newest first, with whether it counts.
    pub fn decision_log(&mut self, inv: Uuid) -> Result<Vec<DecisionInfo>> {
        self.load(inv)?;
        let g = self.named(inv)?;
        let mut out = Vec::new();
        for d in self.decisions(inv)? {
            let id = decision_id(&d);
            let state = if g.applied.contains(&id) {
                if g.pending.iter().any(|p| p.decision == id) { "pending" } else { "applied" }
            } else if g.waiting.contains(&id) {
                "waiting"
            } else {
                "rejected"
            };
            let signer_name = self.name_of(inv, &g, &g.current(&d.signer));
            out.push(DecisionInfo { id, signer: d.signer, signer_name, date: d.date, act: d.act, state });
        }
        out.sort_by(|a, b| b.date.cmp(&a.date).then(b.id.cmp(&a.id)));
        Ok(out)
    }

    /// A member by name, `name#7F3A`, fingerprint (`7F3A`) or the start of their key.
    pub fn resolve_member(&mut self, inv: Uuid, query: &str) -> Result<String> {
        let q = query.trim();
        let view = self.members_view(inv)?;
        let hits: Vec<&MemberInfo> = view
            .members
            .iter()
            .filter(|m| m.name.eq_ignore_ascii_case(q) || super::handle(&m.name, &m.key).eq_ignore_ascii_case(q) || m.fingerprint.eq_ignore_ascii_case(q) || (q.len() >= 6 && m.key.starts_with(&q.to_lowercase())))
            .collect();
        match hits.as_slice() {
            [m] => Ok(m.key.clone()),
            [] => Err(Error::NotFound(format!("membre « {q} »"))),
            _ => Err(Error::Invalid(format!("plusieurs membres s'appellent « {q} » : donne leur empreinte"))),
        }
    }

    // ── decisions, as the app and the command line ask for them ─────────────

    /// Lets someone in by hand (without a link).
    pub fn admit_member(&mut self, inv: Uuid, key: &str, name: &str, role: Role) -> Result<String> {
        self.decide(inv, Act::Admit { key: key.into(), name: name.into(), role, link: None })
    }

    pub fn set_role(&mut self, inv: Uuid, key: &str, role: Role) -> Result<String> {
        self.decide(inv, Act::SetRole { key: key.into(), role })
    }

    /// Takes someone out. They keep the copy they have; they get nothing new.
    pub fn exclude(&mut self, inv: Uuid, key: &str) -> Result<String> {
        self.decide(inv, Act::Exclude { key: key.into() })
    }

    /// A second admin agrees with an exclusion.
    pub fn approve(&mut self, inv: Uuid, decision: &str) -> Result<String> {
        self.decide(inv, Act::Approve { decision: decision.into() })
    }

    /// Leaves the investigation. The owner hands it over first.
    pub fn leave(&mut self, inv: Uuid) -> Result<String> {
        self.decide(inv, Act::Leave)
    }

    /// Hands the investigation over; the owner becomes admin.
    pub fn transfer(&mut self, inv: Uuid, key: &str) -> Result<String> {
        self.decide(inv, Act::Transfer { key: key.into() })
    }

    pub fn set_two_admins(&mut self, inv: Uuid, on: bool) -> Result<String> {
        self.decide(inv, Act::Policy { two_admins: on })
    }

    /// Who may claim the investigation after `days` days without news from the owner (None: nobody).
    pub fn set_successor(&mut self, inv: Uuid, key: Option<&str>, days: u32) -> Result<String> {
        self.decide(inv, Act::Successor { key: key.map(String::from), days })
    }

    /// The successor claims the investigation; it is theirs in 7 days unless the owner shows up.
    pub fn claim(&mut self, inv: Uuid) -> Result<String> {
        self.decide(inv, Act::Claim)
    }

    /// The owner says they are still there (made by itself at each sync while there is a successor).
    pub fn alive(&mut self, inv: Uuid) -> Result<String> {
        self.decide(inv, Act::Alive)
    }

    /// The first decision of a new investigation: this vault owns it.
    pub(super) fn genesis(&mut self, inv: Uuid) -> Result<()> {
        self.ensure_persona(inv)?;
        let (name, key) = (self.author.clone(), self.key_for(inv).unwrap());
        self.decide(inv, Act::Genesis { members: vec![Seat { key, name, role: Role::Owner }] })?;
        Ok(())
    }

    /// The owner says they are there when a successor is set and it has been more than a day.
    pub(super) fn keep_alive(&mut self, inv: Uuid) -> Result<()> {
        let g = self.governance(inv)?;
        let me = self.key_for(inv);
        if g.successor.is_some() && me.is_some() && g.owner == me && g.last_owner.is_none_or(|l| self.now() - l > Duration::days(1)) {
            self.alive(inv)?;
        }
        Ok(())
    }

    /// Checks versions that came from another copy, before they are taken in: each one is signed
    /// by someone who was allowed to write, and only admins rename or change the status.
    pub(super) fn check_incoming(&mut self, inv: Uuid, theirs: Id, ours: Option<Id>) -> Result<()> {
        let g = self.governance(inv)?;
        if g.open {
            return Ok(());
        }
        let mine = match ours {
            Some(o) => self.ancestors(o)?,
            None => HashSet::new(),
        };
        let mut seen = HashSet::new();
        let mut queue = vec![theirs];
        while let Some(id) = queue.pop() {
            if mine.contains(&id) || !seen.insert(id) {
                continue;
            }
            let v: Version = self.get_json(id, kind::VERSION)?;
            // where a copy starts: before it, the versions of the original, which its owner signed for
            if v.investigation != inv && id != theirs {
                continue;
            }
            let trust = self.verify(id)?;
            let ok = v.investigation == inv && match (trust, &v.signer) {
                (super::Trust::Verified, Some(k)) => g.ever_writers.contains(k),
                // versions from before signatures, in investigations from before roles
                (super::Trust::Unsigned, None) => g.implicit,
                _ => false,
            };
            if !ok {
                return Err(Error::Refused(format!(
                    "une version de {} n'a pas été écrite par un membre autorisé : copie refusée",
                    v.author
                )));
            }
            if v.kind != VersionKind::Merge {
                if let (Some(p), Some(k)) = (v.parents.first(), &v.signer) {
                    let (t, pt): (Tree, Tree) = {
                        let pv: Version = self.get_json(*p, kind::VERSION)?;
                        (self.get_json(v.tree, kind::TREE)?, self.get_json(pv.tree, kind::TREE)?)
                    };
                    if (t.title != pt.title || t.status != pt.status) && !g.ever_admins.contains(k) {
                        return Err(Error::Refused(format!(
                            "{} a renommé le projet sans en avoir le droit : copie refusée",
                            v.author
                        )));
                    }
                }
            }
            queue.extend(v.parents);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::super::{act, CreateOptions, NewItem};
    use super::*;
    use crate::crypto::KdfParams;

    fn vault(path: &std::path::Path, author: &str) -> Vault {
        let o = CreateOptions { name: author.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: author.into() };
        Vault::create(path, o).unwrap()
    }

    /// Someone with a copy by file writes in it by going around the checks: the copy comes back refused.
    #[test]
    fn a_version_written_without_the_right_is_refused() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = vault(&dir.path().join("a.hush"), "renard");
        let inv = a.create_investigation("Hébergeur").unwrap();
        a.add_item(inv, NewItem::text("vrai", "x")).unwrap();
        a.save().unwrap();
        let p = dir.path().join("p.hush");
        let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        let mut x = vault(&dir.path().join("x.hush"), "intrus");
        // the original itself, as sync brings it: a file opened by hand would make a copy
        x.receive_only(&p, &code, Some(inv), true).unwrap();
        // what `edit` would refuse
        let w = x.load(inv).unwrap();
        w.tree.title = "Autre chose".into();
        w.actions.push(act("rename", None, "Autre chose"));
        x.commit_inv(inv, VersionKind::Auto, String::new(), None).unwrap();
        x.write_root().unwrap();
        let back = dir.path().join("back.hush");
        let code = x.share(inv, &back, KdfParams::insecure_fast()).unwrap();
        let before = a.history(inv).unwrap().len();
        assert!(matches!(a.receive(&back, &code), Err(Error::Refused(_))));
        assert_eq!(a.history(inv).unwrap().len(), before);
        assert_eq!(a.investigation(inv).unwrap().title, "Hébergeur");
    }
}

#[cfg(test)]
mod legacy {
    use super::super::{CreateOptions, NewItem, Work};
    use super::*;
    use crate::crypto::KdfParams;

    /// An investigation as the versions before roles and faces made it: signed with the vault's
    /// key, no decisions, the members listed in the versions.
    fn old_style(v: &mut Vault, members: Vec<Member>) -> Uuid {
        let inv = Uuid::new_v4();
        v.inv_codecs.insert(inv, crate::crypto::Codec::Plain);
        let tree = Tree {
            uuid: inv,
            title: "Ancienne".into(),
            status: Status::Open,
            summary: String::new(),
            tags: vec![],
            created: Utc::now(),
            items: Default::default(),
            trash: Default::default(),
            links: vec![],
            layout: Default::default(),
            board: Default::default(),
            conflicts: vec![],
            members,
            extra: Default::default(),
        };
        let tree_id = v.put_json(Some(inv), kind::TREE, &tree).unwrap();
        let mut version = Version {
            investigation: inv,
            tree: tree_id,
            parents: vec![],
            author: v.author.clone(),
            date: Utc::now(),
            kind: VersionKind::Auto,
            message: String::new(),
            actions: vec![],
            digest: None,
            signer: None,
            signature: None,
            extra: Default::default(),
        };
        v.sign_version(&mut version, &tree).unwrap();
        let vid = v.put_json(Some(inv), kind::VERSION, &version).unwrap();
        v.root.investigations.insert(inv, InvRef { head: vid, title: tree.title.clone(), status: tree.status, tags: Default::default(), copy_of: None, log: None, lines: None, cards: None, extra: Default::default() });
        v.work.insert(inv, Work { tree, head: Some(vid), actions: vec![] });
        v.root_dirty = true;
        v.write_root().unwrap();
        inv
    }

    fn vault(path: &std::path::Path, author: &str) -> Vault {
        let o = CreateOptions { name: author.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: author.into() };
        let mut v = Vault::create(path, o).unwrap();
        // the key such a vault had
        v.ensure_identity().unwrap();
        v.me.as_mut().unwrap().old = Some(ed25519_dalek::SigningKey::from_bytes(&crate::crypto::random_bytes()));
        v
    }

    #[test]
    fn a_shared_investigation_moves_to_its_own_keys() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = vault(&dir.path().join("a.hush"), "renard");
        let mut b = vault(&dir.path().join("b.hush"), "hibou");
        let (ka, kb) = (a.my_key().unwrap(), b.my_key().unwrap());
        let m = |name: &str, key: &str| Member { name: name.into(), key: key.into(), since: Utc::now(), onion: None, extra: Default::default() };
        let inv = old_style(&mut a, vec![m("renard", &ka), m("hibou", &kb)]);
        assert_eq!(a.governance(inv).unwrap().owner.as_deref(), Some(ka.as_str()), "the first author owns it");

        let p = dir.path().join("p.hush");
        let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        b.receive(&p, &code).unwrap();
        assert_eq!(b.my_role(inv).unwrap(), Some(Role::Writer));
        // hibou writes: first a change of key, signed by its old key
        b.add_item(inv, NewItem::text("de hibou", "x")).unwrap();
        b.save().unwrap();
        let nb = b.key_for(inv).unwrap();
        assert_ne!(nb, kb);
        let back = dir.path().join("back.hush");
        let code = b.share(inv, &back, KdfParams::insecure_fast()).unwrap();
        a.receive(&back, &code).unwrap();

        let g = a.governance(inv).unwrap();
        assert_eq!(g.moved.get(&kb), Some(&nb));
        assert_eq!(g.role(&nb), Some(Role::Writer));
        assert_eq!(g.role(&kb), None);
        assert!(g.ever_writers.contains(&kb) && g.ever_writers.contains(&nb), "old versions stay valid");
        assert!(a.items(inv).unwrap().iter().any(|i| i.title == "de hibou"));

        // renard acts: ownership moves to its own key too
        a.add_item(inv, NewItem::text("de renard", "y")).unwrap();
        a.save().unwrap();
        let na = a.key_for(inv).unwrap();
        let g = a.governance(inv).unwrap();
        assert_eq!(g.owner.as_deref(), Some(na.as_str()));
        assert!(a.persona(inv).unwrap().legacy, "old members may still knock at the vault's address");
        // an exclusion that names the old key reaches the new one
        a.exclude(inv, &kb).unwrap();
        assert_eq!(a.governance(inv).unwrap().role(&nb), None);
    }

    #[test]
    fn nobody_can_move_a_role_to_a_key_they_do_not_hold() {
        let inv = Uuid::new_v4();
        let o = ed25519_dalek::SigningKey::from_bytes(&[1; 32]);
        let ok = hex(o.verifying_key().as_bytes());
        let stolen = hex(ed25519_dalek::SigningKey::from_bytes(&[9; 32]).verifying_key().as_bytes());
        let seats = vec![Seat { key: ok.clone(), name: String::new(), role: Role::Owner }];
        let mut d = Decision {
            investigation: inv,
            prev: vec![],
            signer: ok.clone(),
            date: Utc::now(),
            act: Act::Rekey { new: stolen.clone(), proof: "AAAA".into() },
            sig: String::new(),
            raw_act: None,
            extra: Default::default(),
        };
        use ed25519_dalek::Signer;
        use base64::Engine;
        d.sig = super::super::B64.encode(o.sign(decision_id(&d).as_bytes()).to_bytes());
        let g = replay(inv, &[d], &seats, Utc::now());
        assert_eq!(g.owner.as_deref(), Some(ok.as_str()));
        assert!(g.role(&stolen).is_none());
    }
}
