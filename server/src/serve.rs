//! `crucible-server serve`: HTTPS on every interface at the configured port, answering only this machine, the
//! home network and the tailnet.

use std::net::SocketAddr;
use std::sync::Arc;

use axum_server::tls_rustls::RustlsConfig;

use crate::api::{router, AppState};
use crate::brain::Brain;
use crate::config::Config;
use crate::find::Finder;
use crate::home::Home;
use crate::montage::Montages;
use crate::net::model_place;
use crate::pairing::Pairings;
use crate::paths::Paths;
use crate::plex::Plex;
use crate::plextv::PlexTv;
use crate::recap::Writer;
use crate::sports::runner::Sports;
use crate::store::Store;
use crate::subtitles::Subtitler;
use crate::transcripts::Transcripts;
use crate::{setup, tls};

pub async fn run(paths: &Paths) -> Result<(), String> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let config = Arc::new(Config::load(&paths.config()).map_err(|error| format!("{error}. Run crucible-server setup first."))?);
    let owner_token = std::fs::read_to_string(paths.plex_token()).ok().map(|token| token.trim().to_string());
    let store = Arc::new(Store::open(&paths.database()).map_err(|error| error.to_string())?);
    let identity = tls::load_or_create(paths, &config.name).map_err(|error| error.to_string())?;
    let client = setup::client_id(paths).map_err(|error| error.to_string())?;
    let plex = Plex::new(&config.plex_url, &client);
    let model = config.usable_model().unwrap_or_else(|unused| {
        tracing::warn!("recaps and answers are off: {unused}");
        None
    });
    let writer = model
        .cloned()
        .map(|model| Arc::new(Writer { plex: plex.clone(), brain: Brain::with_stored_key(model, paths), store: store.clone(), config: config.clone() }));
    let transcripts = Arc::new(Transcripts::open(&paths.transcripts()).map_err(|error| error.to_string())?);
    let finder = model
        .filter(|model| Finder::may_use(model))
        .cloned()
        .zip(writer.clone())
        .map(|(model, writer)| Arc::new(Finder::new(plex.clone(), Brain::with_stored_key(model, paths), writer, transcripts)));
    let subtitler = model.cloned().map(|model| Arc::new(Subtitler::new(plex.clone(), Brain::with_stored_key(model, paths), config.clone())));
    let sports = Arc::new(Sports::new(paths.clone(), &config, plex.clone(), store.clone(), owner_token.clone()));
    tokio::spawn(sports.clone().run());
    if let (Some(finder), Some(owner)) = (&finder, &owner_token) {
        let sports = sports.clone();
        tokio::spawn(finder.clone().keep_reading(owner.clone(), move || sports.settings().adult_libraries().collect()));
    }
    let mut state = AppState::new(
        config.clone(),
        store.clone(),
        Arc::new(Pairings::backed_by(store)),
        identity.fingerprint.clone(),
        plex,
        writer,
        Home::new(PlexTv::new(&client), owner_token, config.machine_identifier.clone()),
    );
    state.sports = Some(sports);
    state.subtitler = subtitler;
    state.finder = finder;
    let montages = Arc::new(Montages::new(paths.montages()));
    tokio::spawn({
        let montages = montages.clone();
        async move { montages.keep_tidy().await }
    });
    state.montages = Some(montages);
    let password = std::fs::read_to_string(paths.torrent_password()).ok().map(|password| password.trim().to_string());
    state.torrents = Arc::new(crate::torrents::TorrentLink::new(config.torrents.clone(), password));
    tracing::info!("request downloads: {}", state.torrents.status().await.line());
    let state = Arc::new(state);
    let tls = RustlsConfig::from_pem_file(paths.certificate(), paths.private_key()).await.map_err(|error| error.to_string())?;
    let address = SocketAddr::from(([0, 0, 0, 0], config.port));
    let handle = axum_server::Handle::new();
    let stopping = handle.clone();
    tokio::spawn(async move {
        asked_to_stop().await;
        stopping.graceful_shutdown(Some(std::time::Duration::from_secs(5)));
    });
    tracing::info!(
        %address,
        fingerprint = %identity.fingerprint,
        model = model.map_or("none", |m| m.name.as_str()),
        model_place = ?model.map(|m| model_place(&m.url)),
        "Crucible Server listening"
    );
    axum_server::bind_rustls(address, tls)
        .handle(handle)
        .serve(router(state).into_make_service_with_connect_info::<SocketAddr>())
        .await
        .map_err(|error| format!("Could not listen on port {}: {error}", config.port))
}

/// Returns when the terminal interrupts the server or whoever runs it asks it to end. A container's first process is asked that
/// way too, and ends only if it listens: without this every stop waits ten seconds and then cuts the server off.
pub async fn asked_to_stop() {
    use tokio::signal::unix::{signal, SignalKind};
    match signal(SignalKind::terminate()) {
        Ok(mut ended) => tokio::select! {
            _ = tokio::signal::ctrl_c() => {}
            _ = ended.recv() => {}
        },
        Err(_) => {
            let _ = tokio::signal::ctrl_c().await;
        }
    }
}
