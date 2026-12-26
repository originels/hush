//! How a question leaves the device: through Tor, or straight when someone chose so for a service. Nothing else goes out.

use std::io::{Error as Io, Read, Write};
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::{Duration, Instant};

use hush_net::{Net, Passage, PassageState, Status};
use ureq::http::Uri;
use ureq::unversioned::resolver::{DefaultResolver, ResolvedSocketAddrs, Resolver};
use ureq::unversioned::transport::{ConnectionDetails, Connector, NextTimeout, RustlsConnector, TcpConnector, Transport, TransportAdapter};
use ureq::Agent;

use crate::{Fault, R};

/// How long Tor has to be ready.
const READY: Duration = Duration::from_secs(90);
const WAIT: Duration = Duration::from_secs(40);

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

/// Straight, but never to this device nor to its network: an answer could send there.
#[derive(Debug)]
struct Outside(DefaultResolver);

impl Resolver for Outside {
    fn resolve(&self, uri: &Uri, c: &ureq::config::Config, t: NextTimeout) -> Result<ResolvedSocketAddrs, ureq::Error> {
        let mut all = self.empty();
        for a in self.0.resolve(uri, c, t)?.iter().filter(|a| hush_ip::kind(a.ip()) == hush_ip::Kind::Public) {
            all.push(*a);
        }
        if all.is_empty() { Err(ureq::Error::HostNotFound) } else { Ok(all) }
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

fn config(redirects: u32) -> ureq::config::Config {
    Agent::config_builder()
        .https_only(!cfg!(feature = "fake"))
        .max_redirects(redirects)
        .max_redirects_will_error(false)
        .http_status_as_error(false)
        .proxy(None)
        .user_agent("Mozilla/5.0")
        .timeout_global(Some(WAIT))
        .build()
}

/// Through a door that is ready, by a path of its own. Follows `redirects` at most.
pub fn by_tor(door: &Passage, redirects: u32) -> Agent {
    let through = Through { name: uuid::Uuid::new_v4().simple().to_string(), password: door.password().into() };
    Agent::with_parts(config(redirects), ().chain(TcpConnector::default()).chain(through).chain(RustlsConnector::default()), Door(door.port()))
}

/// Opens the door, by the vault's own Tor when it is on, and waits for it.
pub fn door(net: Option<&Net>) -> Option<Passage> {
    let net = net.filter(|n| !matches!(n.status(), Status::Failed { .. }));
    let door = Passage::open(net).ok()?;
    let end = Instant::now() + READY;
    loop {
        match door.state() {
            PassageState::Ready => return Some(door),
            PassageState::Failed { .. } => return None,
            _ if Instant::now() > end => return None,
            _ => std::thread::sleep(Duration::from_millis(200)),
        }
    }
}

/// The door kept open from one question to the next.
#[derive(Default)]
pub struct Way(std::sync::Mutex<Option<Arc<Passage>>>);

impl Way {
    pub fn close(&self) {
        self.0.lock().unwrap_or_else(|p| p.into_inner()).take();
    }

    /// By Tor, or not at all: a question for Tor never leaves another way.
    pub fn agent(&self, net: Option<Arc<Net>>, tor: bool, redirects: u32) -> R<Agent> {
        if cfg!(feature = "fake") {
            return Ok(Agent::with_parts(config(redirects), TcpConnector::default(), Door(std::env::var("HUSH_FAKE_API").ok().and_then(|p| p.parse().ok()).unwrap_or(9))));
        }
        if !tor {
            return Ok(Agent::with_parts(config(redirects), ().chain(TcpConnector::default()).chain(RustlsConnector::default()), Outside(DefaultResolver::default())));
        }
        let mut held = self.0.lock().unwrap_or_else(|p| p.into_inner());
        if held.as_ref().is_none_or(|d| d.is_lost() || !matches!(d.state(), PassageState::Ready)) {
            *held = None;
            *held = Some(Arc::new(door(net.as_deref()).ok_or(Fault::Tor)?));
        }
        Ok(by_tor(held.as_ref().unwrap(), redirects))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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

    #[test]
    fn straight_never_means_this_device() {
        let c = config(0);
        for u in ["https://localhost/", "https://127.0.0.1/", "https://192.168.1.1/", "https://[::1]/"] {
            let t = NextTimeout { after: Duration::from_secs(2).into(), reason: ureq::Timeout::Resolve };
            assert!(Outside(DefaultResolver::default()).resolve(&u.parse().unwrap(), &c, t).is_err(), "{u}");
        }
    }
}
