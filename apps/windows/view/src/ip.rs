//! What is known of an IP address: read in a file on this device, then, only when asked, in the public registers through
//! Tor. The address itself is never contacted.

use std::io::{Error as Io, Read, Write};
use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::time::{Duration, Instant};

use hush_core::Device;
use hush_net::{Passage, PassageState, Status};
use serde_json::{json, Value};
use ureq::http::Uri;
use ureq::unversioned::resolver::{ResolvedSocketAddrs, Resolver};
use ureq::unversioned::transport::{ConnectionDetails, Connector, NextTimeout, RustlsConnector, TcpConnector, Transport, TransportAdapter};

use super::{Fail, Session, R};

/// How long Tor has to be ready.
const READY: Duration = Duration::from_secs(90);

fn silent() -> Fail {
    Fail::new("network", "Les registres n'ont pas répondu par Tor.")
}

/// Everything goes to the door of Tor, on this device: no name is ever asked of the system.
#[derive(Debug)]
struct Door(u16);

impl Resolver for Door {
    fn resolve(&self, _: &Uri, _: &ureq::config::Config, _: NextTimeout) -> Result<ResolvedSocketAddrs, ureq::Error> {
        let mut all = self.empty();
        all.push(SocketAddr::from(([127, 0, 0, 1], self.0)));
        Ok(all)
    }
}

/// Asks the door for a site by its name (SOCKS5). `name` has circuits of its own.
#[derive(Debug)]
struct Through {
    name: String,
    password: String,
}

fn ask(s: &mut (impl Read + Write), host: &str, port: u16, name: &str, password: &str) -> std::io::Result<()> {
    let no = || Io::other("Tor");
    let short = |t: &str| u8::try_from(t.len()).map_err(|_| no());
    let mut two = [0; 2];
    s.write_all(&[5, 1, 2])?;
    s.flush()?;
    s.read_exact(&mut two)?;
    if two != [5, 2] {
        return Err(no());
    }
    s.write_all(&[&[1, short(name)?], name.as_bytes(), &[short(password)?], password.as_bytes()].concat())?;
    s.flush()?;
    s.read_exact(&mut two)?;
    if two[1] != 0 {
        return Err(no());
    }
    s.write_all(&[&[5, 1, 0, 3, short(host)?], host.as_bytes(), &port.to_be_bytes()].concat())?;
    s.flush()?;
    let mut start = [0; 4];
    s.read_exact(&mut start)?;
    if start[1] != 0 {
        return Err(no());
    }
    let mut left = vec![0; if start[3] == 4 { 18 } else { 6 }];
    s.read_exact(&mut left)
}

impl<In: Transport> Connector<In> for Through {
    type Out = In;

    fn connect(&self, details: &ConnectionDetails, chained: Option<In>) -> Result<Option<In>, ureq::Error> {
        let mut s = TransportAdapter::new(chained.ok_or(ureq::Error::ConnectionFailed)?);
        s.set_timeout(details.timeout);
        ask(&mut s, details.uri.host().ok_or(ureq::Error::ConnectionFailed)?, details.uri.port_u16().unwrap_or(443), &self.name, &self.password)?;
        Ok(Some(s.into_inner()))
    }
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
        let net = self.net().clone().filter(|n| !matches!(n.status(), Status::Failed { .. }));
        let door = Passage::open(net.as_deref()).map_err(|_| silent())?;
        let end = Instant::now() + READY;
        while !matches!(door.state(), PassageState::Ready) {
            if matches!(door.state(), PassageState::Failed { .. }) || Instant::now() > end {
                return Err(silent());
            }
            std::thread::sleep(Duration::from_millis(200));
        }
        let config = || ureq::Agent::config_builder().https_only(true).max_redirects(4).proxy(None).user_agent("Mozilla/5.0").timeout_global(Some(Duration::from_secs(20))).build();
        // each name has a path of its own
        let ask = |url: &str| {
            let through = Through { name: uuid::Uuid::new_v4().simple().to_string(), password: door.password().into() };
            let web = ureq::Agent::with_parts(config(), ().chain(TcpConnector::default()).chain(through).chain(RustlsConnector::default()), Door(door.port()));
            let text = web.get(url).header("Accept", "application/rdap+json").header("Accept-Language", "en").call().and_then(|mut r| r.body_mut().with_config().limit(2 << 20).read_to_string()).ok()?;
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

    /// The name of the site goes to Tor as it is: this device resolves nothing.
    #[test]
    fn the_door_is_asked_by_name() {
        struct Fake(std::io::Cursor<Vec<u8>>, Vec<u8>);
        impl Read for Fake {
            fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
                self.0.read(b)
            }
        }
        impl Write for Fake {
            fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
                self.1.extend(b);
                Ok(b.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }
        let mut f = Fake(std::io::Cursor::new(vec![5, 2, 1, 0, 5, 0, 0, 1, 0, 0, 0, 0, 0, 0]), vec![]);
        ask(&mut f, "rdap.org", 443, "a", "b").unwrap();
        assert_eq!(f.1, [&[5, 1, 2, 1, 1, b'a', 1, b'b', 5, 1, 0, 3, 8][..], b"rdap.org", &[1, 187]].concat());
        // the door refuses
        let mut f = Fake(std::io::Cursor::new(vec![5, 2, 1, 1]), vec![]);
        assert!(ask(&mut f, "rdap.org", 443, "a", "b").is_err());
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
