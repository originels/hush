//! A way to look at a site through Tor: a door on this computer only (SOCKS 5, at 127.0.0.1), whose password only Hush has.
//!
//! What goes in comes out of Tor, or does not come out at all: nothing here ever connects to a site by itself. Each view of
//! a site gives a name of its own, and those of two names never share a circuit. Nothing is kept on disk.

use std::net::IpAddr;
use std::sync::{Arc, Mutex, Weak};
use std::time::Duration;

use arti_client::config::TorClientConfigBuilder;
use arti_client::{IsolationToken, StreamPrefs, TorClient};
use serde::Serialize;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::runtime::Runtime;
use tor_config::ExplicitOrAuto;
use tor_keymgr::config::ArtiKeystoreKind;
use tor_rtcompat::PreferredRuntime;

use crate::{Hop, Inner, Net};

type Client = Arc<TorClient<PreferredRuntime>>;

/// How long to wait for Tor, then for a site.
const READY: Duration = Duration::from_secs(90);
const REACH: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum PassageState {
    Starting,
    Ready,
    Failed { message: String },
}

/// The path a view of a site took: our relays, entry first, and how long it all takes.
#[derive(Debug, Clone, Serialize)]
pub struct Way {
    pub host: String,
    /// The last is a rendezvous when the site is a `.onion`, whose own relays nobody sees.
    pub hops: Vec<Hop>,
    /// From the asking to the answer of the site, in milliseconds.
    pub reached: u64,
    /// There and back through the relays alone, in milliseconds. None: it could not be timed.
    pub trip: Option<u64>,
}

struct Taken {
    name: String,
    way: Way,
    circuit: Weak<tor_proto::client::ClientTunnel>,
}

/// How many paths are remembered while the door is open, in memory only.
const TAKEN: usize = 64;

struct Shared {
    /// The newest is last.
    taken: Mutex<Vec<Taken>>,
    /// Of the vault, when it is on Tor already.
    net: Option<Weak<Inner>>,
    own: Mutex<Option<Client>>,
    failed: Mutex<Option<String>>,
    password: String,
    /// The names that were given, each with its own circuits. The newest is last.
    names: Mutex<Vec<(String, IsolationToken)>>,
}

impl Shared {
    fn client(&self) -> Option<Client> {
        match &self.net {
            Some(n) => n.upgrade()?.client.lock().unwrap().clone(),
            None => self.own.lock().unwrap().clone(),
        }
    }

    async fn wait(&self) -> Option<Client> {
        let end = tokio::time::Instant::now() + READY;
        while tokio::time::Instant::now() < end {
            if let Some(c) = self.client() {
                return Some(c);
            }
            if self.failed.lock().unwrap().is_some() {
                return None;
            }
            tokio::time::sleep(Duration::from_millis(150)).await;
        }
        None
    }

    /// Notes by where a connection went. A later one to the same host takes the place of the first.
    fn note(&self, name: &str, host: &str, client: &Client, stream: &arti_client::DataStream, reached: Duration) {
        use tor_proto::client::stream::ClientStreamCtrl;
        let Some(tunnel) = stream.client_stream_ctrl().and_then(|c| c.tunnel()) else { return };
        let Some(hops) = crate::hops_of(client, stream) else { return };
        let way = Way { host: host.to_string(), hops, reached: reached.as_millis() as u64, trip: None };
        self.keep(Taken { name: name.to_string(), way, circuit: Arc::downgrade(&tunnel) });
    }

    fn keep(&self, t: Taken) {
        let mut all = self.taken.lock().unwrap();
        all.retain(|o| o.name != t.name || o.way.host != t.way.host);
        all.push(t);
        if all.len() > TAKEN {
            all.remove(0);
        }
    }

    /// The path of a view to a host, or the first it took when that host was reached by none.
    fn way(&self, name: &str, host: &str) -> Option<(Way, Weak<tor_proto::client::ClientTunnel>)> {
        let all = self.taken.lock().unwrap();
        let mut mine = all.iter().filter(|t| t.name == name);
        let t = mine.clone().find(|t| t.way.host.eq_ignore_ascii_case(host)).or_else(|| mine.next())?;
        Some((t.way.clone(), t.circuit.clone()))
    }

    fn apart(&self, name: &str) -> IsolationToken {
        let mut names = self.names.lock().unwrap();
        if let Some((_, t)) = names.iter().find(|(n, _)| n == name) {
            return *t;
        }
        let token = IsolationToken::new();
        names.push((name.to_string(), token));
        if names.len() > 64 {
            names.remove(0);
        }
        token
    }
}

/// Dropping it closes the door, and what goes through it.
pub struct Passage {
    rt: Option<Runtime>,
    shared: Arc<Shared>,
    port: u16,
    _dir: Option<tempfile::TempDir>,
}

impl Passage {
    /// Opens the door at once; what comes in waits for Tor. `net`: the vault's, whose place in Tor is used if it has one.
    pub fn open(net: Option<&Net>) -> Result<Passage, String> {
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(2).thread_name("hush-web").enable_all().build().map_err(|e| e.to_string())?;
        let listener = rt.block_on(TcpListener::bind(("127.0.0.1", 0))).map_err(|e| e.to_string())?;
        let port = listener.local_addr().map_err(|e| e.to_string())?.port();
        let shared = Arc::new(Shared {
            net: net.map(|n| Arc::downgrade(&n.inner)),
            own: Mutex::new(None),
            failed: Mutex::new(None),
            taken: Mutex::new(vec![]),
            password: uuid::Uuid::new_v4().simple().to_string(),
            names: Mutex::new(vec![]),
        });
        let dir = if net.is_none() { Some(tempfile::Builder::new().prefix("hush-web-").tempdir().map_err(|e| e.to_string())?) } else { None };
        if let Some(d) = &dir {
            let (s, state, cache) = (shared.clone(), d.path().join("state"), d.path().join("cache"));
            rt.spawn(async move {
                match join(state, cache).await {
                    Ok(c) => *s.own.lock().unwrap() = Some(c),
                    Err(e) => *s.failed.lock().unwrap() = Some(e),
                }
            });
        }
        let s = shared.clone();
        rt.spawn(async move {
            while let Ok((stream, _)) = listener.accept().await {
                let s = s.clone();
                tokio::spawn(async move { serve(stream, s).await });
            }
        });
        Ok(Passage { rt: Some(rt), shared, port, _dir: dir })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    pub fn password(&self) -> &str {
        &self.shared.password
    }

    /// Whether the vault it came by has left Tor.
    pub fn is_lost(&self) -> bool {
        self.shared.net.as_ref().is_some_and(|n| n.upgrade().is_none_or(|i| *i.stopped.borrow())) || self.shared.failed.lock().unwrap().is_some()
    }

    pub fn state(&self) -> PassageState {
        if let Some(message) = self.shared.failed.lock().unwrap().clone() {
            return PassageState::Failed { message };
        }
        if self.shared.client().is_some() { PassageState::Ready } else { PassageState::Starting }
    }

    /// Whether an address is the one of a Tor relay, by Tor's own list. None: the list is not there yet.
    pub fn is_relay(&self, ip: IpAddr) -> Option<bool> {
        relay(&*self.shared.client()?, ip)
    }

    /// The path the view `name` takes to a host, timed now. None: it has not reached anything yet.
    pub fn way(&self, name: &str, host: &str) -> Option<Way> {
        let (mut way, circuit) = self.shared.way(name, host)?;
        if let Some(c) = circuit.upgrade() {
            way.trip = self.rt.as_ref().unwrap().block_on(trip(&c)).map(|d| d.as_millis() as u64);
        }
        Some(way)
    }

    /// The names an address goes by, asked of a relay: neither the address nor its owner sees who asks.
    pub fn names(&self, ip: IpAddr) -> Result<Vec<String>, String> {
        let s = self.shared.clone();
        self.rt.as_ref().unwrap().block_on(async move {
            let c = s.wait().await.ok_or("Tor ne répond pas")?;
            let mut prefs = StreamPrefs::new();
            prefs.set_isolation(IsolationToken::new());
            tokio::time::timeout(REACH, c.resolve_ptr_with_prefs(ip, &prefs)).await.map_err(|_| "Tor ne répond pas")?.map_err(|e| e.to_string())
        })
    }
}

impl Drop for Passage {
    fn drop(&mut self) {
        self.shared.own.lock().unwrap().take();
        if let Some(rt) = self.rt.take() {
            rt.shutdown_background();
        }
    }
}

fn relay(client: &TorClient<PreferredRuntime>, ip: IpAddr) -> Option<bool> {
    use tor_linkspec::HasAddrs;
    let list = client.dirmgr().ok()?.timely_netdir().ok()?;
    let found = list.relays().any(|r| r.addrs().any(|a| a.ip() == ip));
    Some(found)
}

/// Times the circuit the site is seen by, up to its last relay: that one is asked to « resolve » what is already an
/// address, reserved for documentation (as `ping` in lib.rs). The site is not involved.
async fn trip(c: &Arc<tor_proto::client::ClientTunnel>) -> Option<Duration> {
    let mut best: Option<Duration> = None;
    for _ in 0..2 {
        let start = std::time::Instant::now();
        match tokio::time::timeout(Duration::from_secs(8), c.resolve("192.0.2.1")).await {
            // a refusal has made the trip too
            Ok(Ok(_) | Err(tor_proto::Error::ResolveError(_))) => {}
            _ => return best,
        }
        let took = start.elapsed();
        best = Some(best.map_or(took, |b| b.min(took)));
    }
    best
}

async fn join(state: std::path::PathBuf, cache: std::path::PathBuf) -> Result<Client, String> {
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
    let mut b = TorClientConfigBuilder::from_directories(state, cache);
    b.storage().keystore().primary().kind(ExplicitOrAuto::Explicit(ArtiKeystoreKind::Ephemeral));
    let config = b.build().map_err(|e| e.to_string())?;
    TorClient::create_bootstrapped(config).await.map_err(|e| format!("Tor : {e}"))
}

/// One connection of a view: who it is, where it wants to go, then what goes both ways.
async fn serve(mut from: TcpStream, s: Arc<Shared>) {
    let Ok(Some((name, host, port))) = tokio::time::timeout(Duration::from_secs(10), hello(&mut from, &s.password)).await else { return };
    let said = |code: u8| [5, code, 0, 1, 0, 0, 0, 0, 0, 0];
    let mut prefs = StreamPrefs::new();
    prefs.set_isolation(s.apart(&name));
    prefs.connect_to_onion_services(arti_client::config::BoolOrAuto::Explicit(true));
    let Some(client) = s.wait().await else {
        let _ = from.write_all(&said(1)).await;
        return;
    };
    let start = std::time::Instant::now();
    match tokio::time::timeout(REACH, client.connect_with_prefs((host.as_str(), port), &prefs)).await {
        Ok(Ok(mut to)) => {
            s.note(&name, &host, &client, &to, start.elapsed());
            if from.write_all(&said(0)).await.is_ok() {
                let _ = tokio::io::copy_bidirectional(&mut from, &mut to).await;
            }
        }
        // the host does not answer
        _ => { let _ = from.write_all(&said(4)).await; }
    }
}

/// The beginning of a SOCKS 5 connection (RFC 1928 and 1929). None: it is not one of ours, or asks for what is not done.
async fn hello(s: &mut TcpStream, password: &str) -> Option<(String, String, u16)> {
    let count = { let h = bytes(s, 2).await?; (h[0] == 5).then_some(h[1])? };
    let ways = bytes(s, count.into()).await?;
    if !ways.contains(&2) {
        // without a password, anyone on this computer could go by here
        let _ = s.write_all(&[5, 0xff]).await;
        return None;
    }
    s.write_all(&[5, 2]).await.ok()?;
    let head = bytes(s, 2).await?;
    let name = String::from_utf8(bytes(s, head[1].into()).await?).ok()?;
    let long = bytes(s, 1).await?[0];
    let given = bytes(s, long.into()).await?;
    let same = given.len() == password.len() && given.iter().zip(password.bytes()).fold(0, |d, (a, b)| d | (a ^ b)) == 0;
    s.write_all(&[1, u8::from(!same)]).await.ok()?;
    if !same {
        return None;
    }
    let ask = bytes(s, 4).await?;
    let host = match ask[3] {
        1 => IpAddr::from(<[u8; 4]>::try_from(bytes(s, 4).await?).ok()?).to_string(),
        3 => { let n = bytes(s, 1).await?[0]; String::from_utf8(bytes(s, n.into()).await?).ok()? }
        4 => IpAddr::from(<[u8; 16]>::try_from(bytes(s, 16).await?).ok()?).to_string(),
        _ => return None,
    };
    let port = bytes(s, 2).await?;
    if ask[1] != 1 {
        // only connections: nothing goes out by UDP
        let _ = s.write_all(&[5, 7, 0, 1, 0, 0, 0, 0, 0, 0]).await;
        return None;
    }
    Some((name, host, u16::from_be_bytes([port[0], port[1]])))
}

async fn bytes(s: &mut TcpStream, n: usize) -> Option<Vec<u8>> {
    let mut b = vec![0; n];
    s.read_exact(&mut b).await.ok()?;
    Some(b)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A door that is not on Tor: what it answers before that.
    fn shared(password: &str) -> Arc<Shared> {
        Arc::new(Shared { taken: Mutex::new(vec![]), net: None, own: Mutex::new(None), failed: Mutex::new(Some("non".into())), password: password.into(), names: Mutex::new(vec![]) })
    }

    async fn talk(password: &str, given: &str, command: u8) -> Vec<u8> {
        let l = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let at = l.local_addr().unwrap();
        let s = shared(password);
        tokio::spawn(async move { serve(l.accept().await.unwrap().0, s).await });
        let mut c = TcpStream::connect(at).await.unwrap();
        let mut said = vec![5, 1, 2, 1, 1, b'a', given.len() as u8];
        said.extend(given.bytes());
        said.extend([5, command, 0, 3, 11]);
        said.extend(b"example.com");
        said.extend(443u16.to_be_bytes());
        c.write_all(&said).await.unwrap();
        let mut out = vec![];
        let _ = c.read_to_end(&mut out).await;
        out
    }

    #[tokio::test]
    async fn only_hush_goes_by_the_door() {
        // refused before anything is asked
        assert_eq!(talk("abc", "abd", 1).await, [5, 2, 1, 1]);
        // known, but without Tor: nothing goes out
        assert_eq!(talk("abc", "abc", 1).await, [5, 2, 1, 0, 5, 1, 0, 1, 0, 0, 0, 0, 0, 0]);
        // UDP would not go by Tor
        assert_eq!(talk("abc", "abc", 3).await, [5, 2, 1, 0, 5, 7, 0, 1, 0, 0, 0, 0, 0, 0]);
    }

    #[test]
    fn each_view_has_its_own_circuits() {
        let s = shared("a");
        assert!(s.apart("un") == s.apart("un") && s.apart("un") != s.apart("deux"));
    }

    #[test]
    fn a_view_finds_its_own_path() {
        let s = shared("a");
        let put = |name: &str, host: &str, reached| s.keep(Taken { name: name.into(), way: Way { host: host.into(), hops: vec![], reached, trip: None }, circuit: Weak::new() });
        put("un", "site.org", 1);
        put("un", "images.org", 2);
        put("deux", "site.org", 3);
        put("un", "site.org", 4);
        assert_eq!(s.way("un", "Site.org").unwrap().0.reached, 4);
        // a host reached by none: the path of that view, never the one of another
        assert_eq!(s.way("deux", "images.org").unwrap().0.reached, 3);
        assert!(s.way("trois", "site.org").is_none());
        for i in 0..100 {
            put("un", &i.to_string(), i);
        }
        assert_eq!(s.taken.lock().unwrap().len(), TAKEN);
    }

    /// Needs the Tor network: cargo test -p hush-net passage -- --ignored
    #[test]
    #[ignore]
    fn a_relay_is_known_by_its_address() {
        use tor_linkspec::HasAddrs;
        let p = Passage::open(None).unwrap();
        let c = p.rt.as_ref().unwrap().block_on(p.shared.wait()).unwrap();
        let ip = c.dirmgr().unwrap().timely_netdir().unwrap().relays().find_map(|r| r.addrs().next().map(|a| a.ip())).unwrap();
        assert_eq!(p.is_relay(ip), Some(true));
        assert_eq!(p.is_relay("192.0.2.1".parse().unwrap()), Some(false));
        println!("{:?}", p.names("193.0.6.139".parse().unwrap()));
    }
}
