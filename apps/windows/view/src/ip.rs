//! What is known of an IP address: read in a file on this device, then, only when asked, in the public registers through
//! Tor. The address itself is never contacted.

use std::net::IpAddr;
use std::path::PathBuf;

use hush_core::Device;
use serde_json::{json, Value};

use super::{Fail, Session, R};

fn silent() -> Fail {
    Fail::new("network", "Les registres n'ont pas répondu par Tor.")
}

/// The one that came with the app.
static WITH_APP: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();

/// Where the app keeps the file it came with.
pub fn ip_file(path: PathBuf) {
    let _ = WITH_APP.set(path);
}

impl Session {
    /// The file: beside the accounts of Hush, or the one that came with the app. `HUSH_IP` chooses another.
    fn book(&self) -> Option<hush_ip::Book> {
        let mine = if let Device::Folder(d) = &self.device { d.parent().map(|p| p.join("hush.ip")) } else { None };
        let all: [Option<PathBuf>; 3] = [std::env::var_os("HUSH_IP").map(PathBuf::from), mine, WITH_APP.get().cloned()];
        all.into_iter().flatten().find_map(|p| hush_ip::Book::open(&p).ok())
    }

    /// For each address: what it is for, and where its network says it is. Null: it is not an address.
    pub fn ips(&self, ips: &[String]) -> Value {
        let mut book = self.book();
        ips.iter()
            .map(|text| match hush_ip::parse(text) {
                None => Value::Null,
                Some(ip) => json!({ "kind": hush_ip::kind(ip), "found": book.as_mut().and_then(|b| b.look(ip).ok()) }),
            })
            .collect()
    }

    /// Asks the public registers who has the range of an address, through Tor only: { data, relay, names }. Waits on Tor.
    pub fn register(&self, ip: &str) -> R<Value> {
        let ip: IpAddr = hush_ip::parse(ip).filter(|ip| hush_ip::kind(*ip) == hush_ip::Kind::Public).ok_or_else(silent)?;
        let net = self.net().clone();
        let door = hush_explore::door(net.as_deref()).ok_or_else(silent)?;
        // each name has a path of its own
        let ask = |url: &str| {
            let text = hush_explore::by_tor(&door, 4).get(url).header("Accept", "application/rdap+json").header("Accept-Language", "en").call().ok().filter(|r| r.status().is_success())
                .and_then(|mut r| r.body_mut().with_config().limit(2 << 20).read_to_string().ok())?;
            serde_json::from_str::<Value>(&text).ok()
        };
        std::thread::scope(|t| {
            let names = t.spawn(|| door.names(ip).unwrap_or_default());
            // this one sends to the register that knows
            let url = format!("https://rdap.arin.net/registry/ip/{}", ip.to_string().replace('%', ""));
            // a relay at the end of a path may be refused, or slow: another one is tried
            let data = (0..3).find_map(|_| ask(&url));
            let names = names.join().unwrap_or_default();
            let data = data.ok_or_else(silent)?;
            Ok(json!({ "data": data, "relay": door.is_relay(ip), "names": names }))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_private_address_is_never_asked_about() {
        let s = Session::new(Device::memory());
        for ip in ["192.168.1.1", "10.0.0.1", "127.0.0.1", "::1", "not an address"] {
            assert_eq!(s.register(ip).unwrap_err().code, "network", "{ip}");
        }
        assert_eq!(s.ips(&["192.168.1.1".into(), "x".into()]), json!([{ "kind": "private", "found": s.book().map(|_| json!({ "place": null, "network": null })) }, null]));
    }

    /// Needs the Tor network: cargo test -p hush-view ip -- --ignored
    #[test]
    #[ignore]
    fn the_registers_answer_through_tor() {
        let r = Session::new(Device::memory()).register("185.220.101.1").unwrap();
        println!("{} {} {}", r["data"]["name"], r["relay"], r["names"]);
        assert!(r["data"]["startAddress"].is_string());
    }
}
