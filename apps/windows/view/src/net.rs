//! Tor: the open vault answers the members of its projects, and asks them for news. The network calls
//! block for up to a minute; they never hold the vault while they wait.

use std::sync::Arc;

use hush_core::{parse_invite, LinkOptions};
use hush_net::{Joined, Net, Status};
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use super::{closed, members::door, Fail, Session, R};

#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Tor {
    /// The choice kept in the vault.
    On,
    Off,
    /// The computer is on a network again, or Tor gave up a while ago.
    Resume,
    /// No network: the choice stays.
    Pause,
}

fn failed(message: String) -> Fail {
    Fail { code: "network", message }
}

impl Session {
    /// Where Tor stands, and what members did since the last call. `inv`: the project on screen.
    pub fn sync_info(&self, inv: Option<Uuid>) -> R<Value> {
        let net = self.net().clone();
        let mut out = self.with(|v| {
            let i = v.sync_info();
            Ok(json!({ "enabled": i.enabled, "chosen": i.chosen, "door": inv.map(|inv| door(v, inv)) }))
        })?;
        out["tor"] = net.as_ref().map_or(json!({ "state": "off" }), |n| json!(n.status()));
        out["events"] = json!(net.as_ref().map(|n| n.take_events()).unwrap_or_default());
        out["routes"] = json!(net.as_ref().map(|n| n.routes()).unwrap_or_default());
        out["latency"] = json!(net.as_ref().and_then(|n| n.latency_ms()));
        Ok(out)
    }

    pub fn tor(&self, way: Tor) -> R<()> {
        if way != Tor::Pause {
            self.signed()?;
        }
        let mut net = self.net();
        if matches!(way, Tor::On | Tor::Off) {
            self.with(|v| Ok(v.set_sync_enabled(way == Tor::On)?))?;
        }
        let runs = net.as_ref().is_some_and(|n| !matches!(n.status(), Status::Failed { .. }));
        let wanted = way != Tor::Pause && self.with(|v| Ok(v.sync_info().enabled))?;
        if wanted && runs {
            return Ok(());
        }
        if let Some(n) = net.take() {
            n.stop();
        }
        if wanted {
            let v = self.held().clone().ok_or_else(closed)?;
            *net = Some(Arc::new(Net::start(v).map_err(failed)?));
        }
        Ok(())
    }

    /// Asks every member who can be reached: what each one brought, or why not.
    pub fn sync(&self, inv: Uuid) -> R<Value> {
        Ok(json!(self.running()?.sync(inv).map_err(failed)?))
    }

    /// Comes in through an invitation. Turns sync on. Null: there was nothing new to receive.
    pub fn join(&self, code: &str, password: Option<String>) -> R<Value> {
        self.signed()?;
        parse_invite(code)?;
        self.tor(Tor::On)?;
        match self.running()?.join_with(code, password).map_err(failed)? {
            Joined::In { received } => {
                self.with(|v| Ok(v.save()?))?;
                Ok(json!(received))
            }
            // someone must let us in, then the same link is tried again
            Joined::Waiting { message } => Err(Fail { code: "waiting", message }),
        }
    }

    /// A new invitation. Turns sync on: the link works while Tor is up.
    pub fn create_link(&self, inv: Uuid, options: LinkOptions) -> R<Value> {
        self.signed()?;
        self.tor(Tor::On)?;
        let link = self.make_link(inv, options)?;
        self.open_addresses()?;
        Ok(link)
    }

    fn make_link(&self, inv: Uuid, options: LinkOptions) -> R<Value> {
        self.with(|v| {
            let id = v.create_link(inv, options)?;
            v.save()?;
            Ok(json!(v.links(inv).into_iter().find(|l| l.id == id)))
        })
    }

    /// The address of a project shared since Tor started. Later, by itself, if Tor is still starting.
    pub(super) fn open_addresses(&self) -> R<()> {
        let net = self.net().clone();
        net.map_or(Ok(()), |n| n.refresh().map_err(failed))
    }

    fn running(&self) -> R<Arc<Net>> {
        self.net().clone().ok_or_else(|| failed("hors ligne pour l'instant".into()))
    }
}
