//! Tor for Hush (docs/SYNC.md, step 3).
//!
//! While sync is on, the open vault answers at its own `.onion` address, and reaches the other
//! members at theirs. Nothing about Tor is kept on disk: the onion key lives in the vault, Arti's
//! keys stay in memory, and its directory cache sits in a temporary folder removed on close.
//! The protocol itself is in hush-core (`sync_with`, `serve_peer`).

use std::sync::{Arc, Mutex};
use std::time::Duration;

use arti_client::config::onion_service::OnionServiceConfigBuilder;
use arti_client::config::TorClientConfigBuilder;
use arti_client::TorClient;
use futures::StreamExt;
use hush_core::{parse_invite, serve_peer, sync_with, Ask, Received, Vault};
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

/// How many recent connections are kept for the app to show.
const ROUTES_KEPT: usize = 10;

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
    service: Mutex<Option<Arc<tor_hsservice::RunningOnionService>>>,
    events: Mutex<Vec<Event>>,
    routes: Mutex<Vec<Route>>,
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
            service: Mutex::new(None),
            events: Mutex::new(vec![]),
            routes: Mutex::new(vec![]),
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

    /// What other members did while connected to us, since the last call.
    pub fn take_events(&self) -> Vec<Event> {
        std::mem::take(&mut *self.inner.events.lock().unwrap())
    }

    /// The last connections' paths, most recent first.
    pub fn routes(&self) -> Vec<Route> {
        self.inner.routes.lock().unwrap().clone()
    }

    /// Joins an investigation with an invitation. Blocks until done.
    pub fn join(&self, code: &str) -> Result<Option<Received>, String> {
        let (address, token) = parse_invite(code).map_err(|e| e.to_string())?;
        self.wait_online(CONNECT_TIMEOUT)?;
        self.block_on(session(self.inner.clone(), None, address, Ask::Join(token)))
    }

    /// Syncs an investigation with every member that can be reached. Blocks until done.
    pub fn sync(&self, inv: Uuid) -> Result<Vec<PeerResult>, String> {
        self.wait_online(CONNECT_TIMEOUT)?;
        let peers = self.inner.vault.lock().map_err(|_| "coffre indisponible")?.peers(inv).map_err(|e| e.to_string())?;
        let mut out = Vec::new();
        for (name, address) in peers {
            let r = self.block_on(session(self.inner.clone(), Some(name.clone()), address, Ask::Investigation(inv)));
            out.push(match r {
                Ok(received) => PeerResult { name, received, error: None },
                Err(e) => PeerResult { name, received: None, error: Some(e) },
            });
        }
        Ok(out)
    }

    fn block_on<T>(&self, f: impl std::future::Future<Output = T>) -> T {
        self.rt.as_ref().unwrap().block_on(f)
    }
}

impl Drop for Net {
    fn drop(&mut self) {
        self.inner.service.lock().unwrap().take();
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

    let keypair = tor_llcrypto::pk::ed25519::Keypair::from_bytes(&secret);
    let hsid = tor_hscrypto::pk::HsIdKeypair::from(tor_llcrypto::pk::ed25519::ExpandedKeypair::from(&keypair));
    let svc = OnionServiceConfigBuilder::default()
        .nickname("hush".parse().map_err(|_| "nom de service")?)
        .build()
        .map_err(|e| e.to_string())?;
    let (running, requests) =
        client.launch_onion_service_with_hsid(svc, hsid).map_err(|e| format!("Tor : {e}"))?.ok_or("service désactivé")?;
    let address = running.onion_address().ok_or("adresse inconnue")?.display_unredacted().to_string();
    inner.vault.lock().map_err(|_| "coffre indisponible")?.set_onion_address(&address).map_err(|e| e.to_string())?;
    *inner.client.lock().unwrap() = Some(client);
    *inner.service.lock().unwrap() = Some(running);
    *inner.status.lock().unwrap() = Status::Online { address };

    let mut streams = Box::pin(tor_hsservice::handle_rend_requests(requests));
    while let Some(req) = streams.next().await {
        let inner = inner.clone();
        tokio::spawn(async move {
            let Ok(stream) = req.accept(Connected::new_empty()).await else { return };
            record(&inner, None, false, &stream);
            let bridge = SyncIoBridge::new(stream);
            let vault = inner.vault.clone();
            let r = tokio::task::spawn_blocking(move || serve_peer(&vault, bridge)).await;
            let event = match r {
                Ok(Ok(received)) => Event { received, error: None },
                Ok(Err(e)) => Event { received: None, error: Some(e.to_string()) },
                Err(_) => Event { received: None, error: Some("erreur interne".into()) },
            };
            inner.events.lock().unwrap().push(event);
        });
    }
    Ok(())
}

async fn session(inner: Arc<Inner>, peer: Option<String>, address: String, ask: Ask) -> Result<Option<Received>, String> {
    let client = inner.client.lock().unwrap().clone().ok_or("Tor n'est pas prêt")?;
    let stream = tokio::time::timeout(CONNECT_TIMEOUT, client.connect((address.as_str(), 1)))
        .await
        .map_err(|_| OFFLINE.to_string())?
        .map_err(|_| OFFLINE.to_string())?;
    record(&inner, Some(peer.unwrap_or_else(|| "invitation".into())), true, &stream);
    let bridge = SyncIoBridge::new(stream);
    let vault = inner.vault.clone();
    tokio::task::spawn_blocking(move || sync_with(&vault, bridge, ask))
        .await
        .map_err(|_| "erreur interne".to_string())?
        .map_err(|e| e.to_string())
}

/// Notes the relays a connection goes through, looked up in the Tor directory.
fn record(inner: &Inner, peer: Option<String>, outgoing: bool, stream: &arti_client::DataStream) {
    let Some(hops) = hops_of(inner, stream) else { return };
    let mut routes = inner.routes.lock().unwrap();
    routes.insert(0, Route { peer, outgoing, at: chrono_now(), hops });
    routes.truncate(ROUTES_KEPT);
}

fn hops_of(inner: &Inner, stream: &arti_client::DataStream) -> Option<Vec<Hop>> {
    use tor_geoip::HasCountryCode;
    use tor_proto::client::stream::ClientStreamCtrl;
    let client = inner.client.lock().unwrap().clone()?;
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
            },
            None => Hop { nickname: "relais inconnu".into(), country: None },
        })
        .collect::<Vec<_>>();
    (!hops.is_empty()).then_some(hops)
}

fn chrono_now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}
