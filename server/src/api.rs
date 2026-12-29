//! `/crucible/v1`: hello and pairing for anyone on the home network or tailnet, everything else for paired devices
//! only, each request also carrying the person's own Plex token for this server.

use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use axum::extract::{ConnectInfo, DefaultBodyLimit, Path, Query, Request, State};
use axum::http::{HeaderMap, StatusCode};
use axum::middleware::{self, Next};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post, put};
use axum::{Json, Router};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::choices::{self, Bell, Choices};
use crate::config::{Config, Policy};
use crate::find::Finder;
use crate::home::Home;
use crate::jobs::{Jobs, State as JobState};
use crate::montage::{self, MontageError, Montages};
use crate::net::{classify, ModelPlace, Peer};
use crate::pairing::{new_device_token, Pairings, Refused};
use crate::plex::{sanitize_key, Plex, PlexError};
use crate::recap::Writer;
use crate::segments;
use crate::sharpen;
use crate::sports::runner::Sports;
use crate::store::{hash_token, Device, Store};
use crate::subtitles::{Step, Subtitler};

pub const PROTOCOL: u32 = 1;
const ACCEPTED_FOR: Duration = Duration::from_secs(600);
const MAX_WAIT: Duration = Duration::from_secs(25);

/// Everything a request may need.
pub struct AppState {
    pub config: Arc<Config>,
    pub store: Arc<Store>,
    pub pairings: Arc<Pairings>,
    pub fingerprint: String,
    pub plex: Plex,
    pub writer: Option<Arc<Writer>>,
    pub jobs: Jobs,
    pub home: Home,
    pub sports: Option<Arc<Sports>>,
    pub subtitler: Option<Arc<Subtitler>>,
    pub finder: Option<Arc<Finder>>,
    pub torrents: Arc<crate::torrents::TorrentLink>,
    pub montages: Option<Arc<Montages>>,
    pub started: i64,
    bell: Bell,
    accepted: Mutex<HashMap<String, Instant>>,
}

impl AppState {
    pub fn new(
        config: Arc<Config>,
        store: Arc<Store>,
        pairings: Arc<Pairings>,
        fingerprint: String,
        plex: Plex,
        writer: Option<Arc<Writer>>,
        home: Home,
    ) -> Self {
        AppState {
            config,
            store,
            pairings,
            fingerprint,
            plex,
            writer,
            jobs: Jobs::default(),
            home,
            sports: None,
            subtitler: None,
            finder: None,
            torrents: Arc::new(crate::torrents::TorrentLink::new(None, None)),
            montages: None,
            started: crate::store::now(),
            bell: Bell::default(),
            accepted: Mutex::new(HashMap::new()),
        }
    }
}

type Shared = Arc<AppState>;

/// An error as every Midgar service writes it: a code, a sentence and what to do.
pub struct ApiError {
    status: StatusCode,
    code: &'static str,
    message: String,
    hint: Option<&'static str>,
}

impl ApiError {
    pub(crate) fn new(status: StatusCode, code: &'static str, message: impl Into<String>) -> Self {
        ApiError { status, code, message: message.into(), hint: None }
    }

    pub(crate) fn hint(mut self, hint: &'static str) -> Self {
        self.hint = Some(hint);
        self
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({"error": {"code": self.code, "message": self.message, "hint": self.hint}}))).into_response()
    }
}

impl From<PlexError> for ApiError {
    fn from(error: PlexError) -> Self {
        match error {
            PlexError::Unauthorized => ApiError::new(StatusCode::FORBIDDEN, "plex_refused", "Plex does not let this account see that."),
            PlexError::NotFound(_) => ApiError::new(StatusCode::NOT_FOUND, "not_found", "Plex has no such item."),
            other => {
                ApiError::new(StatusCode::BAD_GATEWAY, "plex_unreachable", other.to_string()).hint("Check that Plex Media Server is running on this machine.")
            }
        }
    }
}

/// Who is asking: a paired device on behalf of a Plex account.
struct Caller {
    device: Device,
    plex_token: String,
    person: String,
}

pub fn router(state: Shared) -> Router {
    let v1 = Router::new()
        .route("/hello", get(hello))
        .route("/pair", post(pair))
        .route("/pair/confirm", post(pair_confirm))
        .route("/pair/code", post(pair_code))
        .route("/pair/code/{id}", delete(withdraw_code))
        .route("/devices", get(devices))
        .route("/devices/{id}", delete(remove_device))
        .route("/brain", get(brain))
        .route("/overview", get(overview))
        .route("/segments/{rating_key}", get(segments_for))
        .route("/arrivals", post(arrivals))
        .route("/montage", post(make_montage))
        .route("/choices", get(read_choices).put(keep_choices))
        .route("/recaps", post(start_recap))
        .route("/recaps/{id}", get(collect))
        .route("/questions", post(start_question))
        .route("/questions/{id}", get(collect))
        .route("/subtitles", post(start_subtitles))
        .route("/subtitles/{id}", get(collect))
        .route("/find", post(find))
        .route("/sports", get(sports_status).put(sports_settings))
        .route("/sports/run", post(sports_run))
        .route("/sports/checks", post(sports_checks))
        .route("/sports/catalog", put(sports_catalog_key).delete(sports_catalog_forget))
        .route("/sports/items/{rating_key}/card", get(sports_card))
        .route("/sports/items/{rating_key}/redo", post(sports_redo))
        .route("/sports/items/{rating_key}/undo", post(sports_undo))
        .route("/sports/libraries/{key}/undo", post(sports_undo_library))
        .route("/sports/libraries/{key}/items", get(sports_library_items));
    Router::new()
        .nest("/crucible/v1", v1)
        .layer(DefaultBodyLimit::max(1 << 20))
        .layer(middleware::from_fn(only_nearby))
        .layer(middleware::from_fn(protocol_header))
        .with_state(state)
}

pub(crate) async fn only_nearby(ConnectInfo(address): ConnectInfo<SocketAddr>, request: Request, next: Next) -> Response {
    if classify(address.ip()) == Peer::Outside {
        return ApiError::new(StatusCode::FORBIDDEN, "outside", "Crucible Server answers only this machine, the home network and your tailnet.")
            .into_response();
    }
    next.run(request).await
}

pub(crate) async fn protocol_header(request: Request, next: Next) -> Response {
    let mut response = next.run(request).await;
    response.headers_mut().insert("Crucible-Protocol", PROTOCOL.into());
    response
}

fn bearer(headers: &HeaderMap) -> Option<&str> {
    headers.get("authorization")?.to_str().ok()?.strip_prefix("Bearer ").map(str::trim)
}

fn device_of(state: &AppState, headers: &HeaderMap) -> Result<Device, ApiError> {
    let token = bearer(headers).ok_or_else(|| {
        ApiError::new(StatusCode::UNAUTHORIZED, "not_paired", "This device is not paired.").hint("Pair it in Crucible: Settings, Crucible Server.")
    })?;
    state.store.device_for_token(token).map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string()))?.ok_or_else(|| {
        ApiError::new(StatusCode::UNAUTHORIZED, "not_paired", "This device is not paired any more.")
            .hint("Pair it again in Crucible: Settings, Crucible Server.")
    })
}

/// A paired device plus a Plex token this Plex server accepts, within the owner's policy.
async fn caller(state: &AppState, headers: &HeaderMap) -> Result<Caller, ApiError> {
    let device = device_of(state, headers)?;
    let (plex_token, hashed) = admit(state, headers).await?;
    Ok(Caller { device, plex_token, person: hashed[..16].to_string() })
}

/// The Plex token a request carries, when Plex accepts it for this server and the owner's policy lets its person in;
/// with its hash, which names the person without keeping the token.
async fn admit(state: &AppState, headers: &HeaderMap) -> Result<(String, String), ApiError> {
    let plex_token = headers
        .get("crucible-plex-token")
        .and_then(|value| value.to_str().ok())
        .map(str::trim)
        .filter(|token| !token.is_empty())
        .ok_or_else(|| ApiError::new(StatusCode::UNAUTHORIZED, "no_plex_token", "The request carries no Plex token."))?
        .to_string();
    let hashed = hash_token(&plex_token);
    let owner = !matches!(state.config.policy, Policy::Everyone) && state.home.is_owner(&plex_token).await;
    match state.config.policy {
        Policy::OnlyMe if !owner => {
            return Err(ApiError::new(StatusCode::FORBIDDEN, "owner_only", "The owner keeps Crucible Server to themselves."));
        }
        Policy::MyPlexHome if !owner => match state.home.admits(&hashed).await {
            Ok(true) => {}
            Ok(false) => return Err(ApiError::new(StatusCode::FORBIDDEN, "home_only", "The owner keeps Crucible Server to their Plex Home.")),
            Err(_) => {
                return Err(ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "home_unknown", "Crucible Server could not ask plex.tv who is in the Plex Home.")
                    .hint("Try again in a minute."));
            }
        },
        _ => {}
    }
    let fresh = {
        let accepted = state.accepted.lock().unwrap_or_else(PoisonError::into_inner);
        accepted.get(&hashed).is_some_and(|at| at.elapsed() < ACCEPTED_FOR)
    };
    if !fresh {
        if !state.plex.accepts(&plex_token).await? {
            return Err(ApiError::new(StatusCode::FORBIDDEN, "plex_refused", "Plex does not accept this account on this server."));
        }
        state.accepted.lock().unwrap_or_else(PoisonError::into_inner).insert(hashed.clone(), Instant::now());
    }
    Ok((plex_token, hashed))
}

async fn hello(State(state): State<Shared>) -> Json<Value> {
    Json(json!({
        "protocol": PROTOCOL,
        "name": state.config.name,
        "version": env!("CARGO_PKG_VERSION"),
        "fingerprint": state.fingerprint,
        "brain": state.writer.is_some(),
        "sports": state.sports.is_some(),
        "subtitles": state.subtitler.is_some(),
        "find": state.finder.is_some(),
        "sportsVersion": 4,
        "arrivals": !state.torrents.is_off(),
        "choices": true,
        "montage": state.montages.is_some(),
        "plexMachineIdentifier": state.config.machine_identifier,
        "addresses": crate::net::reachable_addresses().into_iter().map(|ip| crate::net::host_port(ip, state.config.port)).collect::<Vec<_>>(),
    }))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct PairBegin {
    id: String,
    device_nonce: String,
}

async fn pair(State(state): State<Shared>, Json(body): Json<PairBegin>) -> Result<Json<Value>, ApiError> {
    if body.device_nonce.len() < 16 || body.device_nonce.len() > 128 {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_nonce", "The device nonce must be 16 to 128 characters."));
    }
    let (server_nonce, proof) = state.pairings.begin(&body.id, &body.device_nonce, &state.fingerprint).map_err(refused)?;
    Ok(Json(json!({"serverNonce": server_nonce, "proof": proof})))
}

#[derive(Deserialize)]
struct PairFinish {
    id: String,
    proof: String,
    name: String,
    platform: String,
}

async fn pair_confirm(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<PairFinish>) -> Result<(StatusCode, Json<Value>), ApiError> {
    if state.pairings.is_handed(&body.id) {
        admit(&state, &headers).await?;
    }
    state.pairings.finish(&body.id, &body.proof, &state.fingerprint).map_err(refused)?;
    let token = new_device_token();
    let name: String = body.name.chars().filter(|c| !c.is_control()).take(60).collect();
    let platform: String = body.platform.chars().filter(|c| c.is_ascii_alphanumeric()).take(12).collect();
    let id =
        state.store.add_device(&name, &platform, &token).map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string()))?;
    tracing::info!(device = %id, %platform, "paired a device");
    Ok((StatusCode::CREATED, Json(json!({"deviceId": id, "token": token, "name": state.config.name}))))
}

#[derive(Deserialize)]
struct HandedCode {
    secret: String,
}

/// A paired device hands on a secret another device showed it (an Apple TV's QR code, or one the iPhone made for a
/// nearby Apple TV), so that device can pair by proving it knows the secret. Only a device whose person passes the
/// owner's policy may add one.
async fn pair_code(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<HandedCode>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let caller = caller(&state, &headers).await?;
    let secret = crate::pairing::secret_from_code(&body.secret)
        .ok_or_else(|| ApiError::new(StatusCode::BAD_REQUEST, "bad_secret", "The secret must be 16 bytes of base32."))?;
    state.pairings.open_with(secret, &caller.device.id).map_err(|refusal| match refusal {
        Refused::Busy => ApiError::new(StatusCode::TOO_MANY_REQUESTS, "too_many_pairings", "Too many pairings are open. Try again in a few minutes."),
        _ => ApiError::new(StatusCode::CONFLICT, "secret_reused", "That pairing code is already open or was used."),
    })?;
    tracing::info!(by = %caller.device.id, "a paired device opened a pairing for another device");
    Ok((StatusCode::CREATED, Json(json!({"expiresIn": crate::pairing::LIFETIME.as_secs()}))))
}

/// The device that handed a secret on closes it again, because the device it was for left before using it.
async fn withdraw_code(State(state): State<Shared>, headers: HeaderMap, Path(id): Path<String>) -> Result<Json<Value>, ApiError> {
    let me = device_of(&state, &headers)?;
    if state.pairings.withdraw(&id, &me.id) {
        Ok(Json(json!({"withdrawn": true})))
    } else {
        Err(ApiError::new(StatusCode::NOT_FOUND, "not_found", "This device has no such pairing open."))
    }
}

pub(crate) fn refused(_: Refused) -> ApiError {
    ApiError::new(StatusCode::FORBIDDEN, "pairing_refused", "That pairing code is wrong or has expired.")
        .hint("Run crucible-server pair on the Plex machine for a new one.")
}

async fn devices(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    caller(&state, &headers).await?;
    let devices = state.store.devices().map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string()))?;
    Ok(Json(json!({"devices": devices})))
}

async fn remove_device(State(state): State<Shared>, headers: HeaderMap, Path(id): Path<String>) -> Result<StatusCode, ApiError> {
    let me = device_of(&state, &headers)?;
    if me.id != id {
        let caller = caller(&state, &headers).await?;
        if !state.home.is_owner(&caller.plex_token).await {
            return Err(ApiError::new(StatusCode::FORBIDDEN, "owner_only", "Only the owner can unpair another device."));
        }
    }
    match state.store.remove_device(&id) {
        Ok(true) => {
            state.pairings.revoke_handed_by(&id);
            Ok(StatusCode::NO_CONTENT)
        }
        Ok(false) => Err(ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such device.")),
        Err(error) => Err(ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string())),
    }
}

async fn brain(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    caller(&state, &headers).await?;
    let Some(writer) = &state.writer else { return Ok(Json(json!({"model": null, "reachable": false, "outside": null}))) };
    let reachable = writer.brain.has_model().await.unwrap_or(false);
    let outside = match writer.brain.place() {
        ModelPlace::Own => None,
        ModelPlace::Outside(host) => Some(host),
    };
    Ok(Json(json!({"model": writer.brain.model.name, "reachable": reachable, "outside": outside})))
}

/// What the server has been doing, for the app's Crucible Server page: since when it runs, whether the caller owns
/// it, and how much it keeps (recaps written, events researched, fight cards).
async fn overview(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    let caller = caller(&state, &headers).await?;
    let tallies = state.store.tallies().map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string()))?;
    Ok(Json(json!({
        "started": state.started,
        "owner": state.home.is_owner(&caller.plex_token).await,
        "device": caller.device.id,
        "recaps": tallies.summaries,
        "events": tallies.events,
        "cards": tallies.cards,
        "port": state.config.port,
        "downloads": downloads_overview(&state.torrents.status().await),
    })))
}

async fn segments_for(State(state): State<Shared>, headers: HeaderMap, Path(rating_key): Path<String>) -> Result<Json<Value>, ApiError> {
    let caller = caller(&state, &headers).await?;
    let key = sanitize_key(&rating_key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "Plex has no such item."))?;
    let item = state.plex.item(key, &caller.plex_token).await?;
    let found = segments::make(&item.plex_markers(), &item.plex_chapters(), item.duration.unwrap_or(0));
    let found = match media_input(&state, &item, &caller.plex_token) {
        Some(input) => sharpen::sharpen(found, key, &input).await,
        None => found,
    };
    Ok(Json(json!({"ratingKey": key, "segments": found})))
}

#[derive(Deserialize)]
struct MontageAsk {
    scenes: Vec<SceneAsk>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SceneAsk {
    item: String,
    at_ms: u64,
}

/// A silent MP4 of the scenes asked for, in their order, from titles the person may see.
async fn make_montage(State(state): State<Shared>, headers: HeaderMap, Json(ask): Json<MontageAsk>) -> Result<Response, ApiError> {
    let caller = caller(&state, &headers).await?;
    let montages = state.montages.clone().ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "no_montage", "Crucible Server makes no montages here."))?;
    if ask.scenes.is_empty() || ask.scenes.len() > montage::MOST_SCENES {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_scenes", format!("A montage has 1 to {} scenes.", montage::MOST_SCENES)));
    }
    let mut items = HashMap::new();
    let mut scenes = Vec::with_capacity(ask.scenes.len());
    for scene in &ask.scenes {
        let missing = || ApiError::new(StatusCode::NOT_FOUND, "not_found", "Plex has no such item.");
        let key = sanitize_key(&scene.item).ok_or_else(missing)?;
        if !items.contains_key(key) {
            items.insert(key, state.plex.item(key, &caller.plex_token).await?);
        }
        let item = &items[key];
        let part = item.part().ok_or_else(missing)?;
        scenes.push(montage::Scene {
            input: media_input(&state, item, &caller.plex_token).ok_or_else(missing)?,
            identity: format!("{}|{}", part.id, part.size.unwrap_or(0)),
            at_ms: scene.at_ms,
            light: montage::light(item).map_err(montage_failed)?,
        });
    }
    let begun = Instant::now();
    let made = montages.make(&scenes).await.map_err(montage_failed)?;
    tracing::info!(scenes = scenes.len(), bytes = made.len(), ms = begun.elapsed().as_millis() as u64, "made a montage");
    Ok(([(axum::http::header::CONTENT_TYPE, "video/mp4")], made).into_response())
}

fn montage_failed(error: MontageError) -> ApiError {
    tracing::warn!("no montage: {error}");
    let status = if matches!(error, MontageError::Unsuited(_)) { StatusCode::UNPROCESSABLE_ENTITY } else { StatusCode::INTERNAL_SERVER_ERROR };
    ApiError::new(status, "montage_failed", error.to_string())
}

/// What the server's page says about request downloads: whether they show, and from which qBittorrent.
fn downloads_overview(status: &crate::torrents::Status) -> Value {
    use crate::torrents::Status;
    match status {
        Status::Found { version, .. } => json!({"state": "on", "client": format!("qBittorrent {version}")}),
        Status::Off => json!({"state": "off"}),
        Status::NeedsSignIn { .. } => json!({"state": "signIn"}),
        _ => json!({"state": "missing"}),
    }
}

#[derive(Deserialize)]
struct ArrivalsAsk {
    titles: Vec<crate::torrents::Wanted>,
}

/// The most titles one ask may name: a screen's worth of cards, several times over.
const MOST_ARRIVALS: usize = 200;

/// How the downloads stand for the titles a device shows as asked for, by the id it gave each; titles no torrent brings
/// are left out, and torrent names are never sent.
async fn arrivals(State(state): State<Shared>, headers: HeaderMap, Json(ask): Json<ArrivalsAsk>) -> Result<Json<Value>, ApiError> {
    caller(&state, &headers).await?;
    let torrents = state.torrents.client().await.ok_or_else(|| {
        ApiError::new(StatusCode::NOT_FOUND, "no_torrent_client", "Crucible Server has no qBittorrent to read.")
            .hint("Run crucible-server downloads on the Plex computer to see why.")
    })?;
    if ask.titles.len() > MOST_ARRIVALS {
        return Err(ApiError::new(StatusCode::PAYLOAD_TOO_LARGE, "too_many_titles", format!("Ask about at most {MOST_ARRIVALS} titles at once.")));
    }
    let list = torrents.list().await.map_err(|error| {
        ApiError::new(StatusCode::BAD_GATEWAY, "torrent_client_unreachable", error.to_string()).hint("Check that qBittorrent and its Web UI are running.")
    })?;
    let found: serde_json::Map<String, Value> =
        ask.titles.iter().filter_map(|wanted| crate::torrents::arrival(wanted, &list).map(|arrival| (wanted.id.clone(), json!(arrival)))).collect();
    Ok(Json(json!({"arrivals": found})))
}

fn database(error: rusqlite::Error) -> ApiError {
    ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "database", error.to_string())
}

/// The name the caller's choices are kept under, the same on all of their devices. A token nobody has asked plex.tv about
/// is asked about once and then remembered; while plex.tv cannot say, nobody is guessed, so choices never land under two
/// names.
async fn chooser(state: &AppState, headers: &HeaderMap) -> Result<String, ApiError> {
    let caller = caller(state, headers).await?;
    if let Some(person) = state.store.person_for(&caller.plex_token).map_err(database)? {
        return Ok(person);
    }
    let account = state.home.account(&caller.plex_token).await.map_err(|error| {
        tracing::warn!(%error, "could not ask plex.tv whose choices these are");
        ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "person_unknown", "Crucible Server could not ask plex.tv who you are.").hint("Try again in a minute.")
    })?;
    let person = choices::person(account.as_deref(), &caller.plex_token);
    state.store.remember_person(&caller.plex_token, &person).map_err(database)?;
    Ok(person)
}

#[derive(Deserialize)]
struct ChoicesAsk {
    /// The revision the device already has: with it and `wait`, the answer waits until there is a later one.
    since: Option<i64>,
    wait: Option<u64>,
}

/// The caller's choices, at once or as soon as another of their devices changes one.
async fn read_choices(State(state): State<Shared>, headers: HeaderMap, Query(ask): Query<ChoicesAsk>) -> Result<Json<Value>, ApiError> {
    let person = chooser(&state, &headers).await?;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(ask.wait.unwrap_or(0)).min(MAX_WAIT);
    let bell = state.bell.of(&person);
    loop {
        let rung = bell.notified();
        if ask.since != Some(state.store.choices_revision(&person).map_err(database)?) || tokio::time::timeout_at(deadline, rung).await.is_err() {
            return Ok(Json(json!(state.store.choices(&person).map_err(database)?)));
        }
    }
}

#[derive(Deserialize)]
struct ChoicesSent {
    choices: Choices,
}

/// Takes the choices a device made that are later than the kept ones, answers with everything kept, and wakes the
/// person's other devices.
async fn keep_choices(State(state): State<Shared>, headers: HeaderMap, Json(sent): Json<ChoicesSent>) -> Result<Json<Value>, ApiError> {
    let person = chooser(&state, &headers).await?;
    if let Some((name, _)) = sent.choices.iter().find(|(name, choice)| !choices::is_sound(name, choice)) {
        let name: String = name.chars().filter(|c| !c.is_control()).take(40).collect();
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_choice", format!("Crucible Server cannot keep the choice {name}.")));
    }
    let now_ms = crate::store::now() * 1000 + 999;
    let (book, changed) = state.store.merge_choices(&person, sent.choices, now_ms).map_err(database)?.ok_or_else(|| {
        ApiError::new(StatusCode::PAYLOAD_TOO_LARGE, "too_many_choices", format!("Crucible Server keeps at most {} choices a person.", choices::MOST_CHOICES))
    })?;
    if changed {
        state.bell.of(&person).notify_waiters();
    }
    Ok(Json(json!(book)))
}

/// Where ffmpeg reads the item's file: on this machine when the path resolves here, else through Plex.
fn media_input(state: &AppState, item: &crate::plex::Item, token: &str) -> Option<String> {
    let part = item.part()?;
    if let Some(local) = part.file.as_deref().map(|file| state.config.local_path(file)).filter(|path| path.exists()) {
        return Some(local.to_string_lossy().into_owned());
    }
    let key = part.key.as_deref().filter(|key| key.starts_with("/library/parts/"))?;
    Some(format!("{}{}?X-Plex-Token={}", state.plex.base(), key, token))
}

fn writer(state: &AppState) -> Result<Arc<Writer>, ApiError> {
    state.writer.clone().ok_or_else(|| {
        ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "no_model", "Crucible Server has no model set up.")
            .hint("Run crucible-server setup on the Plex machine and choose a model.")
    })
}

fn language(headers: &HeaderMap, body: Option<&str>) -> String {
    body.map(String::from)
        .or_else(|| {
            headers.get("accept-language").and_then(|value| value.to_str().ok()).and_then(|value| value.split(',').next()).map(|value| value.trim().to_string())
        })
        .unwrap_or_else(|| "en".into())
}

fn finished_keys(keys: Vec<String>) -> Result<Vec<String>, ApiError> {
    if keys.len() > 500 || keys.iter().any(|key| sanitize_key(key).is_none()) {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_finished", "finished must be at most 500 rating keys."));
    }
    Ok(keys)
}

#[derive(Deserialize)]
struct RecapRequest {
    finished: Vec<String>,
    language: Option<String>,
}

async fn start_recap(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<RecapRequest>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let caller = caller(&state, &headers).await?;
    let writer = writer(&state)?;
    let finished = finished_keys(body.finished)?;
    if !state.jobs.has_room(&caller.person) {
        return Err(ApiError::new(StatusCode::TOO_MANY_REQUESTS, "busy", "A recap or answer for you is still being written."));
    }
    let language = language(&headers, body.language.as_deref());
    let token = caller.plex_token.clone();
    let id = state
        .jobs
        .start(&caller.person, async move { writer.recap(&finished, &token, &language).await.map(|recap| json!(recap)).map_err(|error| error.to_string()) });
    tracing::info!(device = %caller.device.id, job = %id, "recap started");
    Ok((StatusCode::ACCEPTED, Json(json!({"id": id}))))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SubtitlesRequest {
    item: String,
    language: Option<String>,
    #[serde(default = "selects")]
    select: bool,
    #[serde(default)]
    from_speech: bool,
}

fn selects() -> bool {
    true
}

/// Starts making subtitles for an item in the caller's language (or the one asked for), written beside the video
/// and chosen for the caller once Plex lists them. Asked again while they are being made, it answers the job under way.
async fn start_subtitles(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<SubtitlesRequest>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let caller = caller(&state, &headers).await?;
    let subtitler = state.subtitler.clone().ok_or_else(|| {
        ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "no_model", "Crucible Server has no model to translate with.")
            .hint("Choose one with crucible-server model.")
    })?;
    let item = sanitize_key(&body.item).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "Plex has no such item."))?.to_string();
    let language = language(&headers, body.language.as_deref());
    let about = format!("subtitles:{item}:{language}");
    if let Some(id) = state.jobs.running(&caller.person, &about) {
        tracing::info!(device = %caller.device.id, job = %id, "joined subtitles already being made");
        return Ok((StatusCode::ACCEPTED, Json(json!({"id": id}))));
    }
    if !state.jobs.has_room(&caller.person) {
        return Err(ApiError::new(StatusCode::TOO_MANY_REQUESTS, "busy", "Something for you is still being made."));
    }
    let token = caller.plex_token.clone();
    let id = state.jobs.start_reporting(&caller.person, Some(about), |reporter| async move {
        let report = |step: Step| reporter.report(json!(step));
        subtitler.make(&item, &language, &token, body.select, body.from_speech, &report).await.map(|made| json!(made)).map_err(|error| error.to_string())
    });
    tracing::info!(device = %caller.device.id, job = %id, "subtitles started");
    Ok((StatusCode::ACCEPTED, Json(json!({"id": id}))))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct QuestionRequest {
    item: String,
    playhead_ms: u64,
    #[serde(default)]
    finished: Vec<String>,
    question: String,
    language: Option<String>,
}

async fn start_question(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<QuestionRequest>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let caller = caller(&state, &headers).await?;
    let writer = writer(&state)?;
    let item = sanitize_key(&body.item).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "Plex has no such item."))?.to_string();
    let finished = finished_keys(body.finished)?;
    if body.question.trim().is_empty() || body.question.chars().count() > 500 {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_question", "Ask in 1 to 500 characters."));
    }
    if !state.jobs.has_room(&caller.person) {
        return Err(ApiError::new(StatusCode::TOO_MANY_REQUESTS, "busy", "A recap or answer for you is still being written."));
    }
    let language = language(&headers, body.language.as_deref());
    let token = caller.plex_token.clone();
    let id = state.jobs.start(&caller.person, async move {
        writer
            .answer(&item, body.playhead_ms, &finished, &body.question, &token, &language)
            .await
            .map(|answer| json!(answer))
            .map_err(|error| error.to_string())
    });
    Ok((StatusCode::ACCEPTED, Json(json!({"id": id}))))
}

fn finder(state: &AppState) -> Result<Arc<Finder>, ApiError> {
    state.finder.clone().ok_or_else(|| {
        ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "no_model", "Crucible Server has no model to search with.")
            .hint("Choose one with crucible-server model.")
    })
}

/// The words of a search, or a refusal when there is nothing to look for in them.
fn sought(query: &str) -> Result<&str, ApiError> {
    let query = query.trim();
    if query.is_empty() || query.chars().count() > crate::find::MOST_CHARS {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "bad_query", format!("Search for 1 to {} characters.", crate::find::MOST_CHARS)));
    }
    Ok(query)
}

fn not_written(error: crate::recap::WriteError) -> ApiError {
    match error {
        crate::recap::WriteError::Plex(error) => error.into(),
        other => ApiError::new(StatusCode::BAD_GATEWAY, "model_failed", other.to_string()).hint("Run crucible-server doctor on the Plex computer to see why."),
    }
}

#[derive(Deserialize)]
struct FindRequest {
    query: String,
    language: Option<String>,
    /// Libraries the person keeps out of their searches, by section key.
    #[serde(default)]
    hidden: Vec<String>,
}

/// What a search in someone's own words means in the libraries they may see. It is answered in the request itself, so a
/// device that searches for something else drops the connection and the model stops working on the old words. Adult
/// libraries are never read for it.
async fn find(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<FindRequest>) -> Result<Json<Value>, ApiError> {
    let caller = caller(&state, &headers).await?;
    let finder = finder(&state)?;
    let query = sought(&body.query)?;
    let mut hidden: std::collections::BTreeSet<String> = body.hidden.into_iter().filter(|key| sanitize_key(key).is_some()).collect();
    if let Some(sports) = &state.sports {
        hidden.extend(sports.settings().adult_libraries());
    }
    let started = Instant::now();
    let found = finder.find(query, &caller.plex_token, &hidden, &language(&headers, body.language.as_deref())).await.map_err(not_written)?;
    tracing::info!(device = %caller.device.id, matches = found.matches.len(), outside = found.outside.len(), ms = started.elapsed().as_millis() as u64, "looked for a described title");
    Ok(Json(json!(found)))
}

#[derive(Deserialize)]
struct WaitQuery {
    wait: Option<u64>,
    /// The progress revision the device already shows; the answer comes as soon as there is a newer one.
    after: Option<u64>,
}

async fn collect(State(state): State<Shared>, headers: HeaderMap, Path(id): Path<String>, Query(query): Query<WaitQuery>) -> Result<Json<Value>, ApiError> {
    let caller = caller(&state, &headers).await?;
    let wait = Duration::from_secs(query.wait.unwrap_or(0)).min(MAX_WAIT);
    match state.jobs.wait(&id, &caller.person, wait, query.after).await {
        None => Err(ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such job.")),
        Some(JobState::Working(progress)) => Ok(Json(json!({"status": "working", "revision": progress.revision, "progress": progress.value}))),
        Some(JobState::Done(result)) => Ok(Json(json!({"status": "ready", "result": result}))),
        Some(JobState::Failed(message)) => Ok(Json(json!({"status": "failed", "message": message}))),
    }
}

fn sports(state: &AppState) -> Result<Arc<Sports>, ApiError> {
    state
        .sports
        .clone()
        .ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "no_sports", "This Crucible Server has no library research.").hint("Update Crucible Server."))
}

/// A caller who is the server's owner, for the routes that change what the server writes into Plex.
async fn owner(state: &AppState, headers: &HeaderMap) -> Result<Caller, ApiError> {
    let caller = caller(state, headers).await?;
    if state.home.is_owner(&caller.plex_token).await {
        Ok(caller)
    } else {
        Err(ApiError::new(StatusCode::FORBIDDEN, "owner_only", "Only the owner of this Plex server can change library research."))
    }
}

/// Where sports research stands: every requirement, the settings, what the server is doing and what it did.
async fn sports_status(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    let caller = caller(&state, &headers).await?;
    let sports = sports(&state)?;
    let is_owner = state.home.is_owner(&caller.plex_token).await;
    let settings = sports.settings();
    let clock = crate::sports::schedule::local_now();
    let mut checks = sports.checks(false).await;
    let ready = crate::sports::checks::ready(&checks);
    let mut status = sports.status();
    if !is_owner {
        for check in &mut checks {
            check.detail.clear();
            check.fix = None;
        }
        status.last_error = None;
    }
    let researched = sports.researched_per_library();
    let libraries: Vec<Value> = sports
        .libraries()
        .await
        .into_iter()
        .filter(|(_, _, other_videos)| *other_videos)
        .map(|(key, title, _)| {
            let researched = researched.get(&key).copied().unwrap_or(0);
            json!({"key": key, "title": title, "chosen": settings.libraries.contains(&key), "kind": settings.kind_of(&key).name(), "researched": researched})
        })
        .collect();
    let (mut items, counts) = sports.items(60);
    if !is_owner {
        items.retain(|item| settings.kind_of(&item.section) != crate::config::Kind::Adult);
        for item in &mut items {
            item.file = item.file.rsplit(['/', '\\']).next().unwrap_or_default().to_string();
        }
        let adult = crate::config::Kind::Adult.name();
        status.running.retain(|current| current.kind != adult);
        status.current = status.running.first().cloned();
    }
    let items: Vec<Value> = items.iter().map(|item| crate::sports::view::item_view(item, settings.kind_of(&item.section))).collect();
    Ok(Json(json!({
        "owner": is_owner,
        "ready": ready,
        "checks": checks,
        "settings": {
            "on": settings.on,
            "engine": settings.engine.as_ref().filter(|_| is_owner).map(|engine| engine.label()),
            "destination": settings.engine.as_ref().filter(|_| is_owner).map(|engine| engine.destination()),
            "agreed": settings.agreed_to_engine(),
            "schedule": settings.schedule.map(|week| week.0.to_vec()),
            "timeZone": crate::sports::schedule::zone_name(&clock),
            "utcOffset": crate::sports::schedule::utc_offset(&clock),
            "weekday": clock.weekday().to_monday_zero_offset(),
            "hour": clock.hour(),
        },
        "libraries": libraries,
        "catalog": is_owner.then(|| catalog_view(&sports)),
        "model": sports.model().filter(|_| is_owner).map(|(name, host)| json!({"name": name, "host": host})),
        "status": status,
        "counts": counts,
        "items": items,
    })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SportsChange {
    on: Option<bool>,
    libraries: Option<Vec<String>>,
    kinds: Option<std::collections::BTreeMap<String, String>>,
    agree: Option<bool>,
    /// The hours research may run, seven masks from Monday; an empty list means any time.
    schedule: Option<Vec<u32>>,
}

/// The owner turns research on or off, chooses libraries, or agrees to where searches go.
async fn sports_settings(State(state): State<Shared>, headers: HeaderMap, Json(change): Json<SportsChange>) -> Result<Json<Value>, ApiError> {
    owner(&state, &headers).await?;
    let sports = sports(&state)?;
    let other_videos: Vec<String> = sports.libraries().await.into_iter().filter(|(_, _, other_videos)| *other_videos).map(|(key, _, _)| key).collect();
    if let Some(chosen) = &change.libraries {
        if let Some(stranger) = chosen.iter().find(|key| !other_videos.contains(key)) {
            return Err(ApiError::new(
                StatusCode::BAD_REQUEST,
                "not_other_videos",
                format!("Library {stranger} is not an Other Videos library on this server."),
            ));
        }
    }
    let schedule = match &change.schedule {
        None => None,
        Some(masks) if masks.is_empty() => Some(None),
        Some(masks) => Some(Some(crate::sports::schedule::Week::from_masks(masks).ok_or_else(|| {
            ApiError::new(StatusCode::BAD_REQUEST, "schedule", "A schedule is seven days of hours, Monday first, with at least one hour chosen.")
        })?)),
    };
    let updated = sports
        .update(|settings| {
            if let Some(schedule) = schedule {
                settings.schedule = schedule.filter(|week| !week.is_always());
            }
            if let Some(on) = change.on {
                settings.on = on;
            }
            if let Some(chosen) = change.libraries {
                settings.libraries = chosen;
            }
            for (section, kind) in change.kinds.iter().flatten() {
                if let Some(kind) = crate::config::Kind::parse(kind) {
                    settings.kinds.insert(section.clone(), kind);
                }
            }
            match change.agree {
                Some(true) => settings.agreed = settings.engine.as_ref().map(|engine| engine.destination()),
                Some(false) => settings.agreed = None,
                None => {}
            }
        })
        .map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "config", error))?;
    tracing::info!(
        on = updated.on,
        libraries = ?updated.libraries,
        kinds = ?updated.kinds,
        agreed = updated.agreed_to_engine(),
        schedule = updated.schedule.map_or_else(|| "any time".to_string(), |week| week.spec()),
        "the owner changed sports research"
    );
    Ok(Json(json!({"on": updated.on, "libraries": updated.libraries, "agreed": updated.agreed_to_engine()})))
}

/// Where the owner's ThePornDB key stands, for the owner's screens.
fn catalog_view(sports: &Sports) -> Value {
    let (set, state) = sports.catalog_state();
    json!({
        "name": crate::sports::catalog::NAME,
        "set": set,
        "account": state.account,
        "problem": state.problem,
        "keysPage": crate::sports::catalog::KEYS_PAGE,
    })
}

#[derive(Deserialize)]
struct CatalogKey {
    key: String,
}

/// The owner gives research their ThePornDB API key; it is kept once the catalog accepts it, and every adult file
/// research could not identify is looked at again.
async fn sports_catalog_key(State(state): State<Shared>, headers: HeaderMap, Json(body): Json<CatalogKey>) -> Result<Json<Value>, ApiError> {
    owner(&state, &headers).await?;
    let sports = sports(&state)?;
    if body.key.trim().is_empty() {
        return Err(ApiError::new(StatusCode::BAD_REQUEST, "catalog_key", "The key is empty."));
    }
    sports.set_catalog_key(Some(&body.key)).await.map_err(|error| ApiError::new(StatusCode::BAD_REQUEST, "catalog_refused", error))?;
    Ok(Json(catalog_view(&sports)))
}

/// The owner stops research asking ThePornDB; its key is forgotten.
async fn sports_catalog_forget(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    owner(&state, &headers).await?;
    let sports = sports(&state)?;
    sports.set_catalog_key(None).await.map_err(|error| ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "config", error))?;
    Ok(Json(catalog_view(&sports)))
}

/// The owner asks the server to look at the libraries now.
async fn sports_run(State(state): State<Shared>, headers: HeaderMap) -> Result<StatusCode, ApiError> {
    owner(&state, &headers).await?;
    sports(&state)?.run_by_hand();
    Ok(StatusCode::ACCEPTED)
}

/// The owner asks for every requirement to be checked again now, the model probed afresh.
async fn sports_checks(State(state): State<Shared>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    owner(&state, &headers).await?;
    let sports = sports(&state)?;
    let checks = sports.checks(true).await;
    if crate::sports::checks::ready(&checks) {
        sports.wake();
    }
    Ok(Json(json!({"ready": crate::sports::checks::ready(&checks), "checks": checks})))
}

/// The owner takes research back from one item: Plex shows it as it was, and it is not researched again until asked.
async fn sports_undo(State(state): State<Shared>, headers: HeaderMap, Path(rating_key): Path<String>) -> Result<StatusCode, ApiError> {
    owner(&state, &headers).await?;
    let key = sanitize_key(&rating_key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such item."))?;
    sports(&state)?.undo(key).await.map_err(|error| ApiError::new(StatusCode::BAD_GATEWAY, "undo_failed", error))?;
    Ok(StatusCode::NO_CONTENT)
}

/// The owner takes research back from a whole library; it runs on, item after item, after the answer.
async fn sports_undo_library(State(state): State<Shared>, headers: HeaderMap, Path(key): Path<String>) -> Result<StatusCode, ApiError> {
    owner(&state, &headers).await?;
    let section = sanitize_key(&key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such library."))?.to_string();
    let sports = sports(&state)?.clone();
    tokio::spawn(async move {
        sports.undo_library(&section).await;
    });
    Ok(StatusCode::ACCEPTED)
}

/// What research made of every file of one library, for the owner's clean-up of it: `matched`, `edited`, `attention`,
/// `refused`, `failed` or `undone` per rating key, with the reason beside those that need a look.
async fn sports_library_items(State(state): State<Shared>, headers: HeaderMap, Path(key): Path<String>) -> Result<Json<Value>, ApiError> {
    owner(&state, &headers).await?;
    let section = sanitize_key(&key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such library."))?;
    let items: Vec<Value> =
        sports(&state)?
            .states_of(section)
            .into_iter()
            .map(|(rating_key, state, note)| {
                if note.is_empty() {
                    json!({"ratingKey": rating_key, "state": state})
                } else {
                    json!({"ratingKey": rating_key, "state": state, "note": note})
                }
            })
            .collect();
    Ok(Json(json!({"section": section, "items": items})))
}

/// The fight card of a researched sports file, for anyone the server admits: who fights whom, in which part, with
/// photos, flags, ranks and records going into the event, and never a result.
async fn sports_card(State(state): State<Shared>, headers: HeaderMap, Path(rating_key): Path<String>) -> Result<Json<Value>, ApiError> {
    caller(&state, &headers).await?;
    let key = sanitize_key(&rating_key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such item."))?;
    let (card, part) = sports(&state)?.card(key).await.ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "no_card", "Research has no card for that item."))?;
    Ok(Json(json!({"ratingKey": key, "part": part, "card": card})))
}

/// The owner asks for one item to be researched again from scratch.
async fn sports_redo(State(state): State<Shared>, headers: HeaderMap, Path(rating_key): Path<String>) -> Result<StatusCode, ApiError> {
    owner(&state, &headers).await?;
    let key = sanitize_key(&rating_key).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found", "No such item."))?;
    if sports(&state)?.redo(key) {
        Ok(StatusCode::ACCEPTED)
    } else {
        Err(ApiError::new(StatusCode::NOT_FOUND, "not_found", "Research has not seen that item."))
    }
}
