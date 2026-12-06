//! The first scan. Before Crucible Server knows whose Plex server this is, `setup` listens where the server will and
//! shows a pairing code. The first device to prove it read that code is asked who it is: every device sends the Plex
//! token of the person holding it, and the account behind that token must own the Plex server on this machine. One
//! scan then both signs Crucible Server in and pairs the device, so the owner never types a code at plex.tv/link.
//!
//! The exchange is the one every pairing uses, so the server proves it knows the code before the device says anything
//! about itself, and a token only ever travels to the listener whose certificate the code named. A device whose
//! account does not own the Plex server is refused, its code is spent, and `setup` shows another.

use std::future::Future;
use std::net::SocketAddr;
use std::pin::Pin;
use std::sync::Arc;

use axum::extract::{DefaultBodyLimit, State};
use axum::http::{HeaderMap, StatusCode};
use axum::middleware;
use axum::routing::{get, post};
use axum::{Json, Router};
use axum_server::tls_rustls::RustlsConfig;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::sync::mpsc;

use crate::api::{only_nearby, protocol_header, refused, ApiError, PROTOCOL};
use crate::pairing::{new_device_token, Pairings, Shown};
use crate::paths::Paths;
use crate::plextv::{owned_server, PlexTv};
use crate::store::Store;

/// The owner as the first scan found them: the token Crucible Server keeps for their Plex server, their name at Plex
/// and what Plex calls the server.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Owner {
    pub token: String,
    pub username: String,
    pub server_name: String,
}

/// Why a token is not the owner's.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NotOwner {
    /// It belongs to this Plex account, which does not own the Plex server here.
    Another(String),
    /// plex.tv could not say whose it is.
    Unknown(String),
}

/// What the listener tells `setup`: the scan that made a device the owner's first, one that was refused, or one from
/// a Crucible too old to say who holds it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Scan {
    Claimed { owner: Owner, device: String },
    Refused(NotOwner),
    Unnamed,
}

type Asked = Pin<Box<dyn Future<Output = Result<Owner, NotOwner>> + Send>>;
/// Who a Plex token belongs to, when its account owns the Plex server on this machine.
pub type OwnerCheck = Arc<dyn Fn(String) -> Asked + Send + Sync>;

/// Asks plex.tv whether a token's account owns the Plex server with this machine identifier.
pub fn asks_plextv(client: &str, machine: &str) -> OwnerCheck {
    let (client, machine) = (client.to_string(), machine.to_string());
    Arc::new(move |token: String| {
        let (client, machine) = (client.clone(), machine.clone());
        Box::pin(async move {
            let plextv = PlexTv::new(&client);
            let account = plextv.account(&token).await.map_err(|error| NotOwner::Unknown(error.to_string()))?;
            let resources = plextv.resources(&token).await.map_err(|error| NotOwner::Unknown(error.to_string()))?;
            let server = owned_server(&resources, &machine).ok_or_else(|| NotOwner::Another(account.username.clone()))?;
            Ok(Owner { token: server.access_token.clone().unwrap_or(token), username: account.username, server_name: server.name.clone() })
        })
    })
}

/// What the listener holds while no owner is known.
pub struct Waiting {
    pub pairings: Pairings,
    pub fingerprint: String,
    pub name: String,
    pub machine: String,
    pub port: u16,
    store: Arc<Store>,
    check: OwnerCheck,
    scans: mpsc::UnboundedSender<Scan>,
}

impl Waiting {
    pub fn new(fingerprint: &str, name: &str, machine: &str, port: u16, store: Arc<Store>, check: OwnerCheck) -> (Arc<Self>, mpsc::UnboundedReceiver<Scan>) {
        let (scans, heard) = mpsc::unbounded_channel();
        let waiting =
            Waiting { pairings: Pairings::default(), fingerprint: fingerprint.into(), name: name.into(), machine: machine.into(), port, store, check, scans };
        (Arc::new(waiting), heard)
    }

    /// What `/hello` says while no owner is known: the same as a set-up server, plus that it is waiting for one.
    pub fn hello(&self) -> Value {
        json!({
            "protocol": PROTOCOL,
            "name": self.name,
            "version": env!("CARGO_PKG_VERSION"),
            "fingerprint": self.fingerprint,
            "brain": false,
            "sports": false,
            "sportsVersion": 4,
            "plexMachineIdentifier": self.machine,
            "awaitingOwner": true,
            "addresses": crate::net::reachable_addresses().into_iter().map(|ip| crate::net::host_port(ip, self.port)).collect::<Vec<_>>(),
        })
    }

    /// The device's proof and the Plex token it carries. A proof that matches spends the code whoever the token belongs
    /// to; the owner's pairs the device and is reported to `setup`, anyone else's is refused and reported too.
    pub async fn confirm(&self, id: &str, proof: &str, plex_token: Option<&str>, name: &str, platform: &str) -> Result<Value, ApiError> {
        let Some(plex_token) = plex_token.map(str::trim).filter(|token| !token.is_empty()) else {
            let _ = self.scans.send(Scan::Unnamed);
            return Err(ApiError::new(
                StatusCode::UNAUTHORIZED,
                "no_plex_token",
                "Crucible Server is not signed in to Plex yet, and this device did not say who it is.",
            )
            .hint("Update Crucible on this device, or sign in with the browser code the computer shows."));
        };
        self.pairings.finish(id, proof, &self.fingerprint).map_err(refused)?;
        let owner = match (self.check)(plex_token.to_string()).await {
            Ok(owner) => owner,
            Err(reason) => {
                let _ = self.scans.send(Scan::Refused(reason.clone()));
                return Err(match reason {
                    NotOwner::Another(_) => {
                        ApiError::new(StatusCode::FORBIDDEN, "not_owner", "The Plex server on this computer belongs to another Plex account.")
                            .hint("Scan the code with a device signed in as the server's owner.")
                    }
                    NotOwner::Unknown(_) => {
                        ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "home_unknown", "Crucible Server could not ask plex.tv who owns this Plex server.")
                            .hint("Check the computer's internet connection and scan the new code.")
                    }
                });
            }
        };
        let token = new_device_token();
        let device: String = name.chars().filter(|c| !c.is_control()).take(60).collect();
        let platform: String = platform.chars().filter(|c| c.is_ascii_alphanumeric()).take(12).collect();
        let id = self
            .store
            .add_device(&device, &platform, &token)
            .map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string()))?;
        let server_name = if owner.server_name.is_empty() { self.name.clone() } else { owner.server_name.clone() };
        let _ = self.scans.send(Scan::Claimed { owner, device });
        Ok(json!({"deviceId": id, "token": token, "name": server_name}))
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Begin {
    id: String,
    device_nonce: String,
}

#[derive(Deserialize)]
struct Finish {
    id: String,
    proof: String,
    name: String,
    platform: String,
}

async fn hello(State(waiting): State<Arc<Waiting>>) -> Json<Value> {
    Json(waiting.hello())
}

async fn begin(State(waiting): State<Arc<Waiting>>, Json(body): Json<Begin>) -> Result<Json<Value>, ApiError> {
    if body.device_nonce.len() < 16 || body.device_nonce.len() > 128 {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_nonce", "The device nonce must be 16 to 128 characters."));
    }
    let (server_nonce, proof) = waiting.pairings.begin(&body.id, &body.device_nonce, &waiting.fingerprint).map_err(refused)?;
    Ok(Json(json!({"serverNonce": server_nonce, "proof": proof})))
}

async fn finish(State(waiting): State<Arc<Waiting>>, headers: HeaderMap, Json(body): Json<Finish>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let plex_token = headers.get("crucible-plex-token").and_then(|value| value.to_str().ok());
    let paired = waiting.confirm(&body.id, &body.proof, plex_token, &body.name, &body.platform).await?;
    Ok((StatusCode::CREATED, Json(paired)))
}

pub fn router(waiting: Arc<Waiting>) -> Router {
    let v1 = Router::new().route("/hello", get(hello)).route("/pair", post(begin)).route("/pair/confirm", post(finish));
    Router::new()
        .nest("/crucible/v1", v1)
        .layer(DefaultBodyLimit::max(1 << 16))
        .layer(middleware::from_fn(only_nearby))
        .layer(middleware::from_fn(protocol_header))
        .with_state(waiting)
}

/// The listener while it runs: what it waits with, what it hears, and the way to stop it.
pub struct Listener {
    pub waiting: Arc<Waiting>,
    pub scans: mpsc::UnboundedReceiver<Scan>,
    handle: axum_server::Handle,
    task: tokio::task::JoinHandle<std::io::Result<()>>,
}

impl Listener {
    /// Listens on the server's port with its certificate; an error when the port is taken, as it is while the service
    /// of an earlier setup runs.
    pub async fn open(paths: &Paths, waiting: Arc<Waiting>, scans: mpsc::UnboundedReceiver<Scan>) -> Result<Self, String> {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let tls = RustlsConfig::from_pem_file(paths.certificate(), paths.private_key()).await.map_err(|error| error.to_string())?;
        let address = SocketAddr::from(([0, 0, 0, 0], waiting.port));
        let handle = axum_server::Handle::new();
        let serving =
            axum_server::bind_rustls(address, tls).handle(handle.clone()).serve(router(waiting.clone()).into_make_service_with_connect_info::<SocketAddr>());
        let task = tokio::spawn(serving);
        if handle.listening().await.is_none() {
            let reason = match task.await {
                Ok(Err(error)) => error.to_string(),
                _ => "it stopped".into(),
            };
            return Err(format!("Could not listen on port {}: {reason}", waiting.port));
        }
        Ok(Listener { waiting, scans, handle, task })
    }

    /// Where it listens, which differs from the asked port only when that was 0.
    pub async fn address(&self) -> Option<SocketAddr> {
        self.handle.listening().await
    }

    /// A new code for the terminal to show.
    pub fn show(&self) -> Shown {
        self.waiting.pairings.open()
    }

    /// Answers what is under way, then frees the port for the service.
    pub async fn close(self) {
        self.handle.graceful_shutdown(Some(std::time::Duration::from_secs(3)));
        let _ = self.task.await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pairing::{device_proof, secret_id, server_proof};

    const FP: &str = "ab12";

    fn owner() -> Owner {
        Owner { token: "server-token".into(), username: "marta".into(), server_name: "Attic".into() }
    }

    fn check() -> OwnerCheck {
        Arc::new(|token: String| {
            Box::pin(async move {
                match token.as_str() {
                    "owner-token" => Ok(owner()),
                    "offline" => Err(NotOwner::Unknown("plex.tv did not answer".into())),
                    _ => Err(NotOwner::Another("guest".into())),
                }
            })
        })
    }

    fn waiting() -> (Arc<Waiting>, mpsc::UnboundedReceiver<Scan>, tempfile::TempDir) {
        let dir = tempfile::tempdir().unwrap();
        let store = Arc::new(Store::open(&dir.path().join("db.sqlite")).unwrap());
        let (waiting, scans) = Waiting::new(FP, "attic-pc", "machine-1", 32499, store, check());
        (waiting, scans, dir)
    }

    fn proofs(waiting: &Waiting) -> (String, String) {
        let shown = waiting.pairings.open();
        let id = secret_id(&shown.secret);
        let (server_nonce, said) = waiting.pairings.begin(&id, "device-nonce-0001", FP).unwrap();
        assert_eq!(said, server_proof(&shown.secret, FP, "device-nonce-0001", &server_nonce));
        (id.clone(), device_proof(&shown.secret, FP, "device-nonce-0001", &server_nonce))
    }

    #[tokio::test]
    async fn the_owners_scan_signs_in_and_pairs_in_one_exchange() {
        let (waiting, mut scans, _dir) = waiting();
        assert_eq!(waiting.hello()["awaitingOwner"], true);
        assert_eq!(waiting.hello()["plexMachineIdentifier"], "machine-1");
        let (id, proof) = proofs(&waiting);
        let paired = waiting.confirm(&id, &proof, Some(" owner-token "), "Marta's iPhone", "ios").await.ok().unwrap();
        assert_eq!(paired["name"], "Attic");
        let token = paired["token"].as_str().unwrap();
        let device = waiting.store.device_for_token(token).unwrap().unwrap();
        assert_eq!(device.id, paired["deviceId"].as_str().unwrap());
        assert_eq!(scans.recv().await, Some(Scan::Claimed { owner: owner(), device: "Marta's iPhone".into() }));
    }

    #[tokio::test]
    async fn a_device_on_the_network_claims_over_the_servers_own_certificate() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        paths.ensure().unwrap();
        let identity = crate::tls::load_or_create(&paths, "attic-pc").unwrap();
        let store = Arc::new(Store::open(&paths.database()).unwrap());
        let (waiting, scans) = Waiting::new(&identity.fingerprint, "attic-pc", "machine-1", 0, store.clone(), check());
        let mut listener = Listener::open(&paths, waiting, scans).await.unwrap();
        let base = format!("https://127.0.0.1:{}/crucible/v1", listener.address().await.unwrap().port());
        let http = reqwest::Client::builder().danger_accept_invalid_certs(true).build().unwrap();

        let hello: Value = http.get(format!("{base}/hello")).send().await.unwrap().json().await.unwrap();
        assert_eq!(hello["awaitingOwner"], true);
        assert_eq!(hello["fingerprint"], identity.fingerprint.as_str());

        let shown = listener.show();
        let id = secret_id(&shown.secret);
        let began: Value =
            http.post(format!("{base}/pair")).json(&json!({"id": id, "deviceNonce": "device-nonce-0001"})).send().await.unwrap().json().await.unwrap();
        let server_nonce = began["serverNonce"].as_str().unwrap();
        assert_eq!(began["proof"], server_proof(&shown.secret, &identity.fingerprint, "device-nonce-0001", server_nonce).as_str());
        let proof = device_proof(&shown.secret, &identity.fingerprint, "device-nonce-0001", server_nonce);
        let finish = json!({"id": id, "proof": proof, "name": "Marta's iPhone", "platform": "ios"});

        let unnamed = http.post(format!("{base}/pair/confirm")).json(&finish).send().await.unwrap();
        assert_eq!(unnamed.status(), 401);
        assert_eq!(listener.scans.recv().await, Some(Scan::Unnamed));

        let claimed = http.post(format!("{base}/pair/confirm")).header("Crucible-Plex-Token", "owner-token").json(&finish).send().await.unwrap();
        assert_eq!(claimed.status(), 201);
        let paired: Value = claimed.json().await.unwrap();
        assert!(store.device_for_token(paired["token"].as_str().unwrap()).unwrap().is_some());
        assert_eq!(listener.scans.recv().await, Some(Scan::Claimed { owner: owner(), device: "Marta's iPhone".into() }));

        let port = listener.address().await.unwrap().port();
        listener.close().await;
        assert!(std::net::TcpListener::bind(("0.0.0.0", port)).is_ok(), "closing frees the port for the service");
    }

    #[tokio::test]
    async fn another_accounts_scan_is_refused_and_spends_the_code() {
        let (waiting, mut scans, _dir) = waiting();
        let (id, proof) = proofs(&waiting);
        assert!(waiting.confirm(&id, &proof, Some("guest-token"), "Phone", "ios").await.is_err());
        assert_eq!(scans.recv().await, Some(Scan::Refused(NotOwner::Another("guest".into()))));
        assert!(waiting.store.devices().unwrap().is_empty());
        assert!(waiting.confirm(&id, &proof, Some("owner-token"), "Phone", "ios").await.is_err(), "a spent code pairs nobody");

        let (id, proof) = proofs(&waiting);
        assert!(waiting.confirm(&id, &proof, Some("offline"), "Phone", "ios").await.is_err());
        assert_eq!(scans.recv().await, Some(Scan::Refused(NotOwner::Unknown("plex.tv did not answer".into()))));
    }

    #[tokio::test]
    async fn a_device_that_does_not_say_who_it_is_keeps_the_code_open() {
        let (waiting, mut scans, _dir) = waiting();
        let (id, proof) = proofs(&waiting);
        assert!(waiting.confirm(&id, &proof, None, "Old app", "ios").await.is_err());
        assert_eq!(scans.recv().await, Some(Scan::Unnamed));
        assert!(waiting.confirm(&id, &proof, Some("  "), "Old app", "ios").await.is_err());
        assert_eq!(scans.recv().await, Some(Scan::Unnamed));
        assert!(waiting.confirm(&id, "wrong", Some("owner-token"), "Stranger", "ios").await.is_err());
        assert!(scans.try_recv().is_err(), "a wrong proof claims and refuses nobody");
        assert!(waiting.confirm(&id, &proof, Some("owner-token"), "Phone", "ios").await.is_ok());
    }
}
