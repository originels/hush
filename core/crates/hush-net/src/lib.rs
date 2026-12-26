//! Tor for Hush (docs/SYNC.md, step 3).
//!
//! While sync is on, each investigation shared with others answers at its own `.onion` address
//! (so nobody can tell two investigations live in the same vault), and reaches the other members
//! at theirs. The vault's own address stays open for investigations shared before that. Nothing about Tor is kept on disk: the onion key lives in the vault, Arti's
//! keys stay in memory, and its directory cache sits in a temporary folder removed on close.
//! The protocol itself is in hush-core (`sync_with`, `serve_peer`).

mod passage;
pub use passage::{Passage, PassageState};

use std::sync::{Arc, Mutex};
use std::time::Duration;

use arti_client::config::onion_service::OnionServiceConfigBuilder;
use arti_client::config::TorClientConfigBuilder;
use arti_client::TorClient;
use futures::StreamExt;
use std::collections::HashMap;

use hush_core::{parse_invite, serve_peer_at, sync_with_password, Ask, Door, Error, Received, Vault};
use uuid::Uuid;
use safelog::DisplayRedacted;
use serde::Serialize;
use tokio::runtime::Runtime;
use tokio_util::io::SyncIoBridge;
use tor_cell::relaycell::msg::Connected;
use tor_config::ExplicitOrAuto;
use tor_keymgr::config::ArtiKeystoreKind;
use tor_rtcompat::PreferredRuntime;

/// How long to wait for the other side to answer.
const CONNECT_TIMEOUT: Duration = Duration::from_secs(60);

const OFFLINE: &str = "hors ligne pour l'instant";

/// Where Tor stands.
#[derive(Debug, Clone, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum Status {
    /// Joining the Tor network (a few seconds).
    Starting,
    /// Reachable at this address.
    Online { address: String },
    Failed { message: String },
}

/// Something another member did while connected to us.
#[derive(Debug, Clone, Serialize)]
pub struct Event {
    pub received: Option<Received>,
    pub error: Option<String>,
}

/// One relay of a Tor circuit, as the Tor directory describes it.
#[derive(Debug, Clone, Serialize)]
pub struct Hop {
    /// The name its operator gave it.
    pub nickname: String,
    /// Two-letter country code, from Tor's own address database; none when unknown.
    pub country: Option<String>,
    /// Its public address, from the Tor directory.
    pub address: Option<String>,
}

/// The path of one connection between this vault and another member.
///
/// Only our half is known: to reach a `.onion`, our circuit ends at a rendezvous relay, and the
/// other member reaches it with three relays of their own that neither side can see.
#[derive(Debug, Clone, Serialize)]
pub struct Route {
    /// The member's name, or none when someone came to us.
    pub peer: Option<String>,
    /// We reached them (true), or they reached us.
    pub outgoing: bool,
    /// Unix time of the connection.
    pub at: i64,
    /// Our relays, entry (guard) first, rendezvous last.
    pub hops: Vec<Hop>,
}

/// How often the round trip through Tor is timed.
const PING_EVERY: Duration = Duration::from_secs(20);
const PING_TIMEOUT: Duration = Duration::from_secs(15);

/// How many recent connections are kept for the app to show.
const ROUTES_KEPT: usize = 10;

/// What came of knocking at an invitation link.
#[derive(Debug, Clone, Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum Joined {
    /// In: the investigation came (None if this vault already had it all).
    In { received: Option<Received> },
    /// The link has a waiting room: try again once someone has let you in.
    Waiting { message: String },
}

/// One member reached, or not.
#[derive(Debug, Clone, Serialize)]
pub struct PeerResult {
    pub name: String,
    pub received: Option<Received>,
    pub error: Option<String>,
}

struct Inner {
    vault: Arc<Mutex<Vault>>,
    status: Mutex<Status>,
    client: Mutex<Option<Arc<TorClient<PreferredRuntime>>>>,
    /// The open addresses: the vault's (None) and one per shared investigation.
    services: Mutex<HashMap<Option<Uuid>, Arc<tor_hsservice::RunningOnionService>>>,
    events: Mutex<Vec<Event>>,
    routes: Mutex<Vec<Route>>,
    /// The last round trip through three relays; none when it could not be timed.
    latency: Mutex<Option<Duration>>,
    /// True once Tor is being left: calls under way give up.
    stopped: tokio::sync::watch::Sender<bool>,
}

/// Tor for one open vault. Dropping it leaves the network.
pub struct Net {
    rt: Option<Runtime>,
    inner: Arc<Inner>,
    _dir: tempfile::TempDir,
}

impl Net {
    /// Starts joining Tor in the background and, once there, answers at the vault's address.
    pub fn start(vault: Arc<Mutex<Vault>>) -> Result<Net, String> {
        let secret = vault.lock().map_err(|_| "coffre indisponible")?.onion_secret().ok_or("la synchronisation par Tor est désactivée")?;
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("hush-tor")
            .enable_all()
            .build()
            .map_err(|e| e.to_string())?;
        let dir = tempfile::Builder::new().prefix("hush-tor-").tempdir().map_err(|e| e.to_string())?;
        let inner = Arc::new(Inner {
            vault,
            status: Mutex::new(Status::Starting),
            client: Mutex::new(None),
            services: Mutex::new(HashMap::new()),
            events: Mutex::new(vec![]),
            routes: Mutex::new(vec![]),
            latency: Mutex::new(None),
            stopped: tokio::sync::watch::Sender::new(false),
        });
        let (i, state, cache) = (inner.clone(), dir.path().join("state"), dir.path().join("cache"));
        rt.spawn(async move {
            if let Err(e) = run(i.clone(), *secret, state, cache).await {
                *i.status.lock().unwrap() = Status::Failed { message: e };
            }
        });
        Ok(Net { rt: Some(rt), inner, _dir: dir })
    }

    pub fn status(&self) -> Status {
        self.inner.status.lock().unwrap().clone()
    }

    /// Waits until Tor is reachable (or has failed).
    pub fn wait_online(&self, timeout: Duration) -> Result<String, String> {
        let end = std::time::Instant::now() + timeout;
        loop {
            match self.status() {
                Status::Online { address } => return Ok(address),
                Status::Failed { message } => return Err(message),
                Status::Starting if std::time::Instant::now() > end => return Err("Tor ne répond pas".into()),
                Status::Starting => std::thread::sleep(Duration::from_millis(200)),
            }
        }
    }

    /// Leaves the network now: a call waiting on another member gives up, without waiting for its time
    /// limit. Needed before dropping when another thread may still be in [`Net::sync`] or [`Net::join_with`].
    pub fn stop(&self) {
        self.inner.stopped.send_replace(true);
        *self.inner.status.lock().unwrap() = Status::Failed { message: OFFLINE.into() };
        self.inner.services.lock().unwrap().clear();
        self.inner.client.lock().unwrap().take();
    }

    /// What other members did while connected to us, since the last call.
    pub fn take_events(&self) -> Vec<Event> {
        std::mem::take(&mut *self.inner.events.lock().unwrap())
    }

    /// The last connections' paths, most recent first.
    pub fn routes(&self) -> Vec<Route> {
        self.inner.routes.lock().unwrap().clone()
    }

    /// How long a round trip through Tor took, last time, in milliseconds.
    pub fn latency_ms(&self) -> Option<u64> {
        self.inner.latency.lock().unwrap().map(|d| d.as_millis() as u64)
    }

    /// Joins an investigation with an invitation. Blocks until done.
    pub fn join(&self, code: &str) -> Result<Option<Received>, String> {
        match self.join_with(code, None)? {
            Joined::In { received } => Ok(received),
            Joined::Waiting { message } => Err(message),
        }
    }

    /// The same, with the link's password if it has one; a waiting room is not an error.
    pub fn join_with(&self, code: &str, password: Option<String>) -> Result<Joined, String> {
        let (address, token) = parse_invite(code).map_err(|e| e.to_string())?;
        self.wait_online(CONNECT_TIMEOUT)?;
        let r = self.block_on(session(self.inner.clone(), None, address, Ask::Join(token), password));
        let joined = match r {
            Ok(received) => Joined::In { received },
            Err(Fault::Waiting(message)) => Joined::Waiting { message },
            Err(Fault::Other(e)) => return Err(e),
        };
        // in: the investigation's own address opens, so the others can reach us
        self.refresh()?;
        Ok(joined)
    }

    /// Opens the addresses of investigations newly shared (a link made, someone let in).
    pub fn refresh(&self) -> Result<(), String> {
        if self.inner.client.lock().unwrap().is_none() {
            return Ok(()); // still starting: every address opens once Tor is there
        }
        let _rt = self.rt.as_ref().unwrap().enter();
        open_doors(&self.inner)
    }

    /// Syncs an investigation with every member that can be reached. Blocks until done.
    pub fn sync(&self, inv: Uuid) -> Result<Vec<PeerResult>, String> {
        self.wait_online(CONNECT_TIMEOUT)?;
        self.refresh()?;
        let peers = self.inner.vault.lock().map_err(|_| "coffre indisponible")?.peers(inv).map_err(|e| e.to_string())?;
        let mut out = Vec::new();
        for (name, address) in peers {
            if *self.inner.stopped.borrow() {
                return Err(OFFLINE.into());
            }
            let r = self.block_on(session(self.inner.clone(), Some(name.clone()), address, Ask::Investigation(inv), None))
                .map_err(Fault::message);
            out.push(match r {
                Ok(received) => PeerResult { name, received, error: None },
                Err(e) => PeerResult { name, received: None, error: Some(e) },
            });
        }
        Ok(out)
    }

    /// Runs a session with another vault, until it ends or [`Net::stop`].
    fn block_on<T>(&self, f: impl std::future::Future<Output = Result<T, Fault>>) -> Result<T, Fault> {
        let mut stopped = self.inner.stopped.subscribe();
        self.rt.as_ref().unwrap().block_on(async {
            let stop = std::pin::pin!(async { drop(stopped.wait_for(|s| *s).await) });
            match futures::future::select(std::pin::pin!(f), stop).await {
                futures::future::Either::Left((r, _)) => r,
                futures::future::Either::Right(_) => Err(Fault::Other(OFFLINE.into())),
            }
        })
    }
}

impl Drop for Net {
    fn drop(&mut self) {
        self.inner.services.lock().unwrap().clear();
        self.inner.client.lock().unwrap().take();
        if let Some(rt) = self.rt.take() {
            rt.shutdown_background();
        }
    }
}

async fn run(inner: Arc<Inner>, secret: [u8; 32], state: std::path::PathBuf, cache: std::path::PathBuf) -> Result<(), String> {
    // rustls needs its crypto chosen once per process; a second call just reports it is already set.
    // ring is deprecated upstream for lacking post-quantum key exchange, but it builds for every target
    // without a C toolchain dance, and Tor's own circuit crypto does not rest on this link TLS.
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
    let mut b = TorClientConfigBuilder::from_directories(state, cache);
    b.storage().keystore().primary().kind(ExplicitOrAuto::Explicit(ArtiKeystoreKind::Ephemeral));
    let config = b.build().map_err(|e| e.to_string())?;
    let client = TorClient::create_bootstrapped(config).await.map_err(|e| format!("Tor : {e}"))?;

    *inner.client.lock().unwrap() = Some(client);
    let address = launch(&inner, Door::Vault, &secret)?;
    inner.vault.lock().map_err(|_| "coffre indisponible")?.set_onion_address(&address).map_err(|e| e.to_string())?;
    open_doors(&inner)?;
    *inner.status.lock().unwrap() = Status::Online { address };
    tokio::spawn(async move {
        loop {
            let took = tokio::time::timeout(PING_TIMEOUT, ping(&inner)).await.ok().flatten();
            *inner.latency.lock().unwrap() = took;
            tokio::time::sleep(PING_EVERY).await;
        }
    });
    Ok(())
}

/// Times a round trip to the third relay of a circuit and back.
///
/// It asks that relay to « resolve » what is already an address (one reserved for documentation):
/// there is no name to look up, and no member is involved.
async fn ping(inner: &Inner) -> Option<Duration> {
    let client = inner.client.lock().unwrap().clone()?;
    let netdir = client.dirmgr().ok()?.timely_netdir().ok()?;
    let circuits = client.circmgr().ok()?;
    let isolation = tor_circmgr::isolation::StreamIsolation::no_isolation();
    let circuit = circuits.get_or_launch_exit((&*netdir).into(), &[], isolation, None).await.ok()?;
    let mut best: Option<Duration> = None;
    for _ in 0..3 {
        let start = std::time::Instant::now();
        match circuit.resolve("192.0.2.1").await {
            // most relays refuse the question, and a refusal has made the trip too
            Ok(_) | Err(tor_circmgr::Error::Protocol { error: tor_proto::Error::ResolveError(_), .. }) => {}
            Err(_) => return None,
        }
        let took = start.elapsed();
        best = Some(best.map_or(took, |b| b.min(took)));
    }
    best
}

/// Opens one address per shared investigation that has none open yet.
fn open_doors(inner: &Arc<Inner>) -> Result<(), String> {
    let doors = inner.vault.lock().map_err(|_| "coffre indisponible")?.doors().map_err(|e| e.to_string())?;
    for (inv, seed) in doors {
        if !inner.services.lock().unwrap().contains_key(&Some(inv)) {
            launch(inner, Door::Investigation(inv), &seed)?;
        }
    }
    Ok(())
}

/// Opens an onion service with this seed, and answers what comes in at it. Returns its address.
fn launch(inner: &Arc<Inner>, door: Door, seed: &[u8; 32]) -> Result<String, String> {
    let client = inner.client.lock().unwrap().clone().ok_or("Tor n'est pas prêt")?;
    let keypair = tor_llcrypto::pk::ed25519::Keypair::from_bytes(seed);
    let hsid = tor_hscrypto::pk::HsIdKeypair::from(tor_llcrypto::pk::ed25519::ExpandedKeypair::from(&keypair));
    let nickname = match door {
        Door::Vault => "hush".to_string(),
        Door::Investigation(inv) => format!("hush-{}", &inv.simple().to_string()[..16]),
    };
    let svc = OnionServiceConfigBuilder::default()
        .nickname(nickname.parse().map_err(|_| "nom de service")?)
        .build()
        .map_err(|e| e.to_string())?;
    let (running, requests) =
        client.launch_onion_service_with_hsid(svc, hsid).map_err(|e| format!("Tor : {e}"))?.ok_or("service désactivé")?;
    let address = running.onion_address().ok_or("adresse inconnue")?.display_unredacted().to_string();
    let key = match door {
        Door::Vault => None,
        Door::Investigation(inv) => Some(inv),
    };
    inner.services.lock().unwrap().insert(key, running);

    let inner = inner.clone();
    tokio::spawn(async move {
        let mut streams = Box::pin(tor_hsservice::handle_rend_requests(requests));
        while let Some(req) = streams.next().await {
            let inner = inner.clone();
            tokio::spawn(async move {
                let Ok(stream) = req.accept(Connected::new_empty()).await else { return };
                record(&inner, None, false, &stream);
                let bridge = SyncIoBridge::new(stream);
                let vault = inner.vault.clone();
                // what is asked must match the address it was asked at
                let r = tokio::task::spawn_blocking(move || serve_peer_at(&vault, bridge, door)).await;
                let event = match r {
                    Ok(Ok(received)) => Event { received, error: None },
                    Ok(Err(e)) => Event { received: None, error: Some(e.to_string()) },
                    Err(_) => Event { received: None, error: Some("erreur interne".into()) },
                };
                inner.events.lock().unwrap().push(event);
            });
        }
    });
    Ok(address)
}

enum Fault {
    Waiting(String),
    Other(String),
}

impl Fault {
    fn message(self) -> String {
        match self {
            Fault::Waiting(m) | Fault::Other(m) => m,
        }
    }
}

async fn session(inner: Arc<Inner>, peer: Option<String>, address: String, ask: Ask, password: Option<String>) -> Result<Option<Received>, Fault> {
    let client = inner.client.lock().unwrap().clone().ok_or(Fault::Other("Tor n'est pas prêt".into()))?;
    let stream = tokio::time::timeout(CONNECT_TIMEOUT, client.connect((address.as_str(), 1)))
        .await
        .map_err(|_| Fault::Other(OFFLINE.into()))?
        .map_err(|_| Fault::Other(OFFLINE.into()))?;
    record(&inner, Some(peer.unwrap_or_else(|| "invitation".into())), true, &stream);
    let bridge = SyncIoBridge::new(stream);
    let vault = inner.vault.clone();
    match tokio::task::spawn_blocking(move || sync_with_password(&vault, bridge, ask, password)).await {
        Err(_) => Err(Fault::Other("erreur interne".into())),
        Ok(Err(Error::Waiting(m))) => Err(Fault::Waiting(m)),
        Ok(Err(e)) => Err(Fault::Other(e.to_string())),
        Ok(Ok(r)) => Ok(r),
    }
}

/// Notes the relays a connection goes through, looked up in the Tor directory.
fn record(inner: &Inner, peer: Option<String>, outgoing: bool, stream: &arti_client::DataStream) {
    let Some(client) = inner.client.lock().unwrap().clone() else { return };
    let Some(hops) = hops_of(&client, stream) else { return };
    let mut routes = inner.routes.lock().unwrap();
    routes.insert(0, Route { peer, outgoing, at: chrono_now(), hops });
    routes.truncate(ROUTES_KEPT);
}

pub(crate) fn hops_of(client: &TorClient<PreferredRuntime>, stream: &arti_client::DataStream) -> Option<Vec<Hop>> {
    use tor_geoip::HasCountryCode;
    use tor_linkspec::HasAddrs;
    use tor_proto::client::stream::ClientStreamCtrl;
    let tunnel = stream.client_stream_ctrl()?.tunnel()?;
    let path = tunnel.as_single_circ().ok()?.all_paths().into_iter().next()?;
    let netdir = client.dirmgr().ok()?.timely_netdir().ok()?;
    let hops = path
        .hops()
        .iter()
        // a virtual hop is the far side of a rendezvous: nothing to show
        .filter_map(|entry| entry.as_chan_target())
        .map(|target| match netdir.by_ids(target) {
            Some(relay) => Hop {
                nickname: relay.rs().nickname().to_string(),
                country: relay.country_code().map(|c| c.as_ref().to_string()),
                address: relay.addrs().next().map(|a| a.ip().to_string()),
            },
            None => Hop { nickname: "relais inconnu".into(), country: None, address: None },
        })
        .collect::<Vec<_>>();
    (!hops.is_empty()).then_some(hops)
}

fn chrono_now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    /// Needs the Tor network: cargo test -p hush-net -- --ignored
    #[test]
    #[ignore]
    fn the_round_trip_is_timed() {
        use std::sync::{Arc, Mutex};
        use std::time::Duration;
        let dir = tempfile::tempdir().unwrap();
        let mut v = hush_core::Vault::create(
            &dir.path().join("t.hush"),
            hush_core::CreateOptions {
                name: "t".into(),
                credentials: None,
                kdf: hush_core::KdfParams::insecure_fast(),
                author: "renard".into(),
            },
        )
        .unwrap();
        v.set_sync_enabled(true).unwrap();
        let net = super::Net::start(Arc::new(Mutex::new(v))).unwrap();
        net.wait_online(Duration::from_secs(60)).unwrap();
        let ms = (0..40).find_map(|_| {
            std::thread::sleep(Duration::from_millis(500));
            net.latency_ms()
        });
        println!("{ms:?} ms");
        assert!(ms.is_some_and(|m| m > 5 && m < 15_000));
    }

    /// The core computes each investigation's address on its own (to put it in links before Tor
    /// is up): it must be the one Tor will answer at.
    #[test]
    fn the_core_computes_the_address_tor_uses() {
        use safelog::DisplayRedacted;
        for seed in [[1u8; 32], [42; 32], [200; 32]] {
            let keypair = tor_llcrypto::pk::ed25519::Keypair::from_bytes(&seed);
            let hsid = tor_hscrypto::pk::HsIdKeypair::from(tor_llcrypto::pk::ed25519::ExpandedKeypair::from(&keypair));
            let id: tor_hscrypto::pk::HsId = tor_hscrypto::pk::HsIdKey::from(&hsid).id();
            let tor = id.display_unredacted().to_string();
            assert_eq!(hush_core::onion_address(keypair.verifying_key().as_bytes()), tor);
        }
    }
}
