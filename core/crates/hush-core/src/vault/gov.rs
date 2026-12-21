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

use super::sign::verify_bytes;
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
            let p = g.pending[i].clone();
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
        match self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?.log {
            Some(id) => self.get_json(id, kind::LOG),
            None => Ok(vec![]),
        }
    }

    fn store_log(&mut self, inv: Uuid, log: &Vec<Decision>) -> Result<()> {
        let id = self.put_json(Some(inv), kind::LOG, log)?;
        let r = self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?;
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
    fn implicit(&mut self, inv: Uuid) -> Result<Vec<Seat>> {
        let head = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?.head;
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
        let log_id = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?.log;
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
        let me = self.my_key();
        let g = self.governance(inv)?;
        Ok(me.and_then(|k| g.role(&k)))
    }

    /// Refuses when this vault's role is below `need`.
    pub(super) fn require(&mut self, inv: Uuid, need: Role) -> Result<()> {
        self.ensure_identity()?;
        let me = self.my_key();
        let g = self.governance(inv)?;
        if g.can(me.as_deref(), need) {
            return Ok(());
        }
        Err(Error::Refused(match me.and_then(|k| g.role(&k)) {
            None => "tu ne fais plus partie de cette enquête".into(),
            Some(r) => format!("ton rôle ({}) ne permet pas de faire ça", r.label()),
        }))
    }

    /// Signs a decision, adds it to the log, and checks it counts. If it does not, nothing is kept.
    pub(super) fn decide(&mut self, inv: Uuid, act: Act) -> Result<String> {
        self.ensure_identity()?;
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
            signer: self.my_key().unwrap(),
            date: latest.map_or(self.now(), |l| l.max(self.now())),
            act,
            sig: String::new(),
        };
        let id = decision_id(&d);
        d.sig = self.sign_bytes(id.as_bytes())?;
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
        self.ensure_identity()?;
        let (name, key) = (self.author.clone(), self.my_key().unwrap());
        self.decide(inv, Act::Genesis { members: vec![Seat { key, name, role: Role::Owner }] })?;
        Ok(())
    }

    /// The owner says they are there when a successor is set and it has been more than a day.
    pub(super) fn keep_alive(&mut self, inv: Uuid) -> Result<()> {
        let g = self.governance(inv)?;
        let me = self.my_key();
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
            let trust = self.verify(id)?;
            let ok = match (trust, &v.signer) {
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
                            "{} a renommé l'enquête sans en avoir le droit : copie refusée",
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
        x.receive(&p, &code).unwrap();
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
