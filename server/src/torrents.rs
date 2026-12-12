//! The owner's qBittorrent, read only: which of its torrents bring a title someone asked Seerr for, and how far along
//! they are. Torrent names never leave the server; a device names the titles it shows and hears back only how each one's
//! download stands.

use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

use crate::config::TorrentClient;

/// How long one read of the torrent list answers every device that asks.
const FRESH_FOR: Duration = Duration::from_secs(3);

/// Where a qBittorrent with its Web UI on is looked for when the config names none.
const PROBED: [&str; 2] = ["http://127.0.0.1:8080", "http://127.0.0.1:8090"];

/// qBittorrent's ETA for a torrent it cannot time.
const ENDLESS_ETA: i64 = 8_640_000;

/// One torrent as qBittorrent lists it.
#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct Torrent {
    pub name: String,
    #[serde(default)]
    pub progress: f64,
    #[serde(default)]
    pub size: i64,
    #[serde(default)]
    pub amount_left: i64,
    #[serde(default)]
    pub dlspeed: i64,
    #[serde(default)]
    pub eta: i64,
    #[serde(default)]
    pub state: String,
}

/// Where a download stands, from moving to finished.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Moving,
    Checking,
    Metadata,
    Queued,
    Stalled,
    Paused,
    Error,
    Done,
}

impl Phase {
    fn of(torrent: &Torrent) -> Phase {
        match torrent.state.as_str() {
            "downloading" | "forcedDL" if torrent.dlspeed > 0 => Phase::Moving,
            "downloading" | "forcedDL" | "stalledDL" => Phase::Stalled,
            "metaDL" | "forcedMetaDL" => Phase::Metadata,
            "queuedDL" => Phase::Queued,
            "pausedDL" | "stoppedDL" => Phase::Paused,
            "checkingDL" | "checkingResumeData" | "moving" | "allocating" => Phase::Checking,
            "error" | "missingFiles" | "unknown" => Phase::Error,
            _ if torrent.progress >= 1.0 => Phase::Done,
            _ => Phase::Done,
        }
    }
}

/// How the downloads that bring one title stand together.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Arrival {
    pub progress: f64,
    pub size: i64,
    pub left: i64,
    pub speed: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub eta: Option<i64>,
    pub phase: Phase,
    pub torrents: usize,
}

/// A title a device shows as asked for, which it wants the download of.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Wanted {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub alternates: Vec<String>,
    #[serde(default)]
    pub year: Option<i32>,
    pub kind: WantedKind,
    #[serde(default)]
    pub seasons: Vec<u32>,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum WantedKind {
    Movie,
    Tv,
}

#[derive(Debug, thiserror::Error)]
pub enum TorrentError {
    #[error("qBittorrent did not answer: {0}")]
    Unreachable(String),
    #[error("qBittorrent refused the sign-in")]
    Refused,
}

/// What looking for the owner's qBittorrent found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    /// The owner turned request downloads off.
    Off,
    /// A qBittorrent that lets this server in.
    Found { url: String, version: String },
    /// A qBittorrent that wants a sign-in; `tried` when the config named a user and it was refused.
    NeedsSignIn { url: String, tried: bool },
    /// Something answers at the address, and it is not qBittorrent's Web UI.
    NotQbittorrent { url: String },
    /// Nothing answers at the address the config names.
    Silent { url: String },
    /// No address is named and none of the usual ones on this computer answers.
    Missing,
}

impl Status {
    /// One line for a person: what was found and, when it is not working, what to do.
    pub fn line(&self) -> String {
        match self {
            Status::Off => "off. Turn it on with crucible-server downloads --on.".into(),
            Status::Found { url, version } => format!("qBittorrent {version} at {url}. Requests in Crucible show its live downloads."),
            Status::NeedsSignIn { url, tried: true } => {
                format!("qBittorrent at {url} refused the user and password. Run crucible-server downloads --username NAME to enter them again.")
            }
            Status::NeedsSignIn { url, .. } => format!(
                "qBittorrent at {url} asks for a sign-in. Run crucible-server downloads --username NAME, or tick \"Bypass authentication for clients on localhost\" in its Web UI options."
            ),
            Status::NotQbittorrent { url } => format!("{url} answers, but it is not qBittorrent's Web UI. Point to it with crucible-server downloads --url."),
            Status::Silent { url } => format!("nothing answers at {url}. Is qBittorrent running with its Web UI on?"),
            Status::Missing => "no qBittorrent found on this computer. Optional: turn on its Web UI (Tools, Options, Web UI), or point to one with crucible-server downloads --url.".into(),
        }
    }

    pub fn works(&self) -> bool {
        matches!(self, Status::Found { .. })
    }
}

/// Looks for the qBittorrent the config names, else one on this computer's usual Web UI ports, and says what it found.
pub async fn look(config: Option<&TorrentClient>, password: Option<String>) -> (Status, Option<Torrents>) {
    match config {
        Some(client) if !client.on => (Status::Off, None),
        Some(client) if !client.url.trim().is_empty() => {
            let torrents = Torrents::new(&client.url, client.username.clone(), password);
            let status = torrents.check().await;
            let works = status.works();
            (status, works.then_some(torrents))
        }
        _ => {
            let mut wanting = None;
            for base in PROBED {
                let candidate = Torrents::new(base, None, None);
                match candidate.check().await {
                    found @ Status::Found { .. } => return (found, Some(candidate)),
                    asks @ Status::NeedsSignIn { .. } => wanting = wanting.or(Some(asks)),
                    _ => {}
                }
            }
            (wanting.unwrap_or(Status::Missing), None)
        }
    }
}

/// The server's link to the owner's qBittorrent: looked for when first needed and again a minute after it was missing,
/// so a qBittorrent started after the server is found without a restart.
pub struct TorrentLink {
    config: Option<TorrentClient>,
    password: Option<String>,
    state: tokio::sync::Mutex<(Option<Arc<Torrents>>, Option<Instant>, Status)>,
}

/// How long a missing qBittorrent is not looked for again.
const LOOK_AGAIN: Duration = Duration::from_secs(60);

impl TorrentLink {
    pub fn new(config: Option<TorrentClient>, password: Option<String>) -> Self {
        TorrentLink { config, password, state: tokio::sync::Mutex::new((None, None, Status::Missing)) }
    }

    pub fn is_off(&self) -> bool {
        self.config.as_ref().is_some_and(|client| !client.on)
    }

    /// The qBittorrent to read, when one is found.
    pub async fn client(&self) -> Option<Arc<Torrents>> {
        self.current().await.0
    }

    /// What was found last, looking again when it is due.
    pub async fn status(&self) -> Status {
        self.current().await.1
    }

    async fn current(&self) -> (Option<Arc<Torrents>>, Status) {
        if self.is_off() {
            return (None, Status::Off);
        }
        let mut state = self.state.lock().await;
        if state.0.is_none() && state.1.is_none_or(|at| at.elapsed() >= LOOK_AGAIN) {
            let (status, found) = look(self.config.as_ref(), self.password.clone()).await;
            *state = (found.map(Arc::new), Some(Instant::now()), status);
        }
        (state.0.clone(), state.2.clone())
    }
}

/// The owner's qBittorrent and its last read torrent list.
pub struct Torrents {
    http: reqwest::Client,
    base: String,
    username: Option<String>,
    password: Option<String>,
    sid: Mutex<Option<String>>,
    cached: tokio::sync::Mutex<Option<(Instant, Arc<Vec<Torrent>>)>>,
}

impl Torrents {
    pub fn new(base: &str, username: Option<String>, password: Option<String>) -> Self {
        let http = reqwest::Client::builder().timeout(Duration::from_secs(8)).connect_timeout(Duration::from_secs(3)).build().expect("an HTTP client builds");
        Torrents { http, base: base.trim_end_matches('/').to_string(), username, password, sid: Mutex::new(None), cached: tokio::sync::Mutex::new(None) }
    }

    pub fn base(&self) -> &str {
        &self.base
    }

    /// qBittorrent's version, when what answers at the address is a qBittorrent that lets this server in.
    pub async fn version(&self) -> Option<String> {
        match self.check().await {
            Status::Found { version, .. } => Some(version),
            _ => None,
        }
    }

    /// Whether a qBittorrent answers at this address, and lets this server in.
    pub async fn check(&self) -> Status {
        let url = self.base.clone();
        match self.get("/api/v2/app/version").await {
            Ok(response) => match response.text().await {
                Ok(text) if text.trim().starts_with('v') && text.trim().len() < 32 => Status::Found { url, version: text.trim().to_string() },
                _ => Status::NotQbittorrent { url },
            },
            Err(TorrentError::Refused) => Status::NeedsSignIn { url, tried: self.username.is_some() },
            Err(TorrentError::Unreachable(_)) => Status::Silent { url },
        }
    }

    /// Every torrent, read at most once in a few seconds however many devices ask.
    pub async fn list(&self) -> Result<Arc<Vec<Torrent>>, TorrentError> {
        let mut cached = self.cached.lock().await;
        if let Some((at, list)) = cached.as_ref() {
            if at.elapsed() < FRESH_FOR {
                return Ok(list.clone());
            }
        }
        let response = self.get("/api/v2/torrents/info").await?;
        let list: Vec<Torrent> = response.json().await.map_err(|error| TorrentError::Unreachable(error.to_string()))?;
        let list = Arc::new(list);
        *cached = Some((Instant::now(), list.clone()));
        Ok(list)
    }

    async fn get(&self, path: &str) -> Result<reqwest::Response, TorrentError> {
        let url = format!("{}{}", self.base, path);
        for attempt in 0..2 {
            let mut request = self.http.get(&url).header("Referer", &self.base);
            if let Some(sid) = self.sid.lock().unwrap_or_else(PoisonError::into_inner).clone() {
                request = request.header("Cookie", format!("SID={sid}"));
            }
            let response = request.send().await.map_err(|error| TorrentError::Unreachable(error.to_string()))?;
            let status = response.status();
            if status.is_success() {
                return Ok(response);
            }
            if (status == reqwest::StatusCode::FORBIDDEN || status == reqwest::StatusCode::UNAUTHORIZED) && attempt == 0 && self.username.is_some() {
                self.sign_in().await?;
                continue;
            }
            return Err(if status == reqwest::StatusCode::FORBIDDEN { TorrentError::Refused } else { TorrentError::Unreachable(status.to_string()) });
        }
        Err(TorrentError::Refused)
    }

    async fn sign_in(&self) -> Result<(), TorrentError> {
        let username = self.username.clone().unwrap_or_default();
        let password = self.password.clone().unwrap_or_default();
        let response = self
            .http
            .post(format!("{}/api/v2/auth/login", self.base))
            .header("Referer", &self.base)
            .form(&[("username", username), ("password", password)])
            .send()
            .await
            .map_err(|error| TorrentError::Unreachable(error.to_string()))?;
        let sid = response
            .headers()
            .get_all("set-cookie")
            .iter()
            .filter_map(|value| value.to_str().ok())
            .find_map(|cookie| cookie.split(';').next()?.trim().strip_prefix("SID=").map(str::to_string))
            .ok_or(TorrentError::Refused)?;
        *self.sid.lock().unwrap_or_else(PoisonError::into_inner) = Some(sid);
        Ok(())
    }
}

/// How the torrents that bring `wanted` stand together, when any do.
pub fn arrival(wanted: &Wanted, torrents: &[Torrent]) -> Option<Arrival> {
    let names: Vec<Vec<String>> =
        std::iter::once(&wanted.title).chain(wanted.alternates.iter()).map(|title| title_words(title)).filter(|w| !w.is_empty()).collect();
    let found: Vec<&Torrent> = torrents.iter().filter(|torrent| names.iter().any(|title| brings(wanted, title, &torrent.name))).collect();
    if found.is_empty() {
        return None;
    }
    let size: i64 = found.iter().map(|t| t.size.max(0)).sum();
    let left: i64 = found.iter().map(|t| t.amount_left.clamp(0, t.size.max(0))).sum();
    let progress = if size > 0 { (size - left) as f64 / size as f64 } else { found.iter().map(|t| t.progress).sum::<f64>() / found.len() as f64 };
    let phases: Vec<Phase> = found.iter().map(|t| Phase::of(t)).collect();
    let phase = phases.iter().copied().filter(|p| *p != Phase::Done).min().unwrap_or(Phase::Done);
    let eta = found.iter().filter(|t| Phase::of(t) == Phase::Moving && t.eta > 0 && t.eta < ENDLESS_ETA).map(|t| t.eta).max();
    Some(Arrival {
        progress: progress.clamp(0.0, 1.0),
        size,
        left,
        speed: found.iter().map(|t| t.dlspeed.max(0)).sum(),
        eta: if phase == Phase::Moving { eta } else { None },
        phase,
        torrents: found.len(),
    })
}

/// Whether a torrent named `name` brings `wanted`: its name starts with the title, followed by the movie's year, or by a
/// season or episode of the show that was asked for.
fn brings(wanted: &Wanted, title: &[String], name: &str) -> bool {
    let words = title_words(&strip_tags(name));
    if words.len() <= title.len() || words[..title.len()] != *title {
        return false;
    }
    let rest = &words[title.len()..];
    match wanted.kind {
        WantedKind::Movie => year_of(&rest[0]).is_some_and(|year| wanted.year.is_none_or(|wanted| (year - wanted).abs() <= 1)),
        WantedKind::Tv => {
            let rest = match year_of(&rest[0]) {
                Some(year) if wanted.year.is_none_or(|wanted| year >= wanted - 1) && rest.len() > 1 => &rest[1..],
                _ => rest,
            };
            match season_of(rest) {
                Some(Some(season)) => wanted.seasons.is_empty() || wanted.seasons.contains(&season),
                Some(None) => true,
                None => false,
            }
        }
    }
}

/// The season a show's torrent names right after its title: `Some(None)` for a whole show or a bare episode number.
fn season_of(rest: &[String]) -> Option<Option<u32>> {
    let first = rest.first()?;
    if let Some(digits) = first.strip_prefix('s') {
        let season: String = digits.chars().take_while(char::is_ascii_digit).collect();
        let after = &digits[season.len()..];
        if !season.is_empty() && season.len() <= 3 && (after.is_empty() || after.starts_with('e')) {
            return Some(season.parse().ok());
        }
    }
    if first == "season" {
        return Some(rest.get(1).and_then(|n| n.parse().ok()));
    }
    if first == "complete" || (first.len() <= 4 && first.chars().all(|c| c.is_ascii_digit())) {
        return Some(None);
    }
    None
}

fn year_of(word: &str) -> Option<i32> {
    (word.len() == 4).then(|| word.parse::<i32>().ok()).flatten().filter(|year| (1900..=2099).contains(year))
}

/// A release name without the group or site tags some put before the title.
fn strip_tags(name: &str) -> String {
    let mut rest = name.trim();
    loop {
        let close = match rest.chars().next() {
            Some('[') => ']',
            Some('(') => ')',
            Some('{') => '}',
            _ => break,
        };
        match rest.find(close) {
            Some(end) => rest = rest[end + 1..].trim_start_matches([' ', '-', '_', '.']),
            None => break,
        }
    }
    rest.to_string()
}

/// A title as plain lowercase words, without its leading article, so a release name spelled any way compares to it.
fn title_words(text: &str) -> Vec<String> {
    let folded: String =
        text.to_lowercase().replace('&', " and ").chars().filter(|c| *c != '\'' && *c != '’').map(|c| if c.is_alphanumeric() { c } else { ' ' }).collect();
    let mut words: Vec<String> = folded.split_whitespace().map(str::to_string).collect();
    if words.len() > 1 && matches!(words[0].as_str(), "the" | "a" | "an") {
        words.remove(0);
    }
    words
}

#[cfg(test)]
mod tests {
    use super::*;

    fn torrent(name: &str, state: &str, progress: f64, size: i64, speed: i64, eta: i64) -> Torrent {
        Torrent { name: name.into(), progress, size, amount_left: ((1.0 - progress) * size as f64) as i64, dlspeed: speed, eta, state: state.into() }
    }

    fn movie(title: &str, year: i32) -> Wanted {
        Wanted { id: "m".into(), title: title.into(), alternates: vec![], year: Some(year), kind: WantedKind::Movie, seasons: vec![] }
    }

    fn show(title: &str, year: i32, seasons: &[u32]) -> Wanted {
        Wanted { id: "s".into(), title: title.into(), alternates: vec![], year: Some(year), kind: WantedKind::Tv, seasons: seasons.to_vec() }
    }

    #[test]
    fn a_movie_matches_its_release_however_the_name_is_spelled() {
        let wanted = movie("Spider-Man: Brand New Day", 2026);
        for name in [
            "Spider Man Brand New Day 2026 UHD 2160p Bluray DoVi TrueHD Atmos7 1 HDR HEVC X265-FZHD",
            "Spider-Man.Brand.New.Day.2026.1080p.WEB-DL",
            "[TGx] Spider-Man Brand New Day (2026) 1080p",
        ] {
            assert!(arrival(&wanted, &[torrent(name, "downloading", 0.4, 100, 5, 60)]).is_some(), "{name}");
        }
    }

    #[test]
    fn a_movie_needs_its_year_right_after_the_title() {
        let wanted = movie("Up", 2009);
        assert!(arrival(&wanted, &[torrent("Up.in.the.Air.2009.1080p", "downloading", 0.5, 10, 1, 1)]).is_none());
        assert!(arrival(&wanted, &[torrent("Up.1989.1080p", "downloading", 0.5, 10, 1, 1)]).is_none());
        assert!(arrival(&wanted, &[torrent("Up.2009.1080p", "downloading", 0.5, 10, 1, 1)]).is_some());
        assert!(arrival(&movie("Blade Runner 2049", 2017), &[torrent("Blade.Runner.2049.2017.2160p", "uploading", 1.0, 10, 0, 0)]).is_some());
    }

    #[test]
    fn a_shows_torrents_match_only_the_seasons_asked_for() {
        let wanted = show("The Lord of the Rings: The Rings of Power", 2022, &[3]);
        assert!(arrival(&wanted, &[torrent("The.Lord.of.the.Rings.The.Rings.of.Power.S03E05.HDR.2160p.WEB.H265-CAKES", "stalledUP", 1.0, 10, 0, 0)]).is_some());
        assert!(arrival(&wanted, &[torrent("The.Lord.of.the.Rings.The.Rings.of.Power.S02E01.2160p", "downloading", 0.1, 10, 1, 1)]).is_none());
        assert!(arrival(&show("Severance", 2022, &[]), &[torrent("Severance.2022.S02.COMPLETE.1080p", "downloading", 0.1, 10, 1, 1)]).is_some());
        assert!(arrival(&show("Severance", 2022, &[]), &[torrent("Severance.Rules.S01E01", "downloading", 0.1, 10, 1, 1)]).is_none());
        assert!(arrival(&show("Frieren", 2023, &[]), &[torrent("[SubsPlease] Frieren - 05 (1080p)", "downloading", 0.1, 10, 1, 1)]).is_some());
    }

    #[test]
    fn several_torrents_add_up_and_the_slowest_part_names_the_phase() {
        let wanted = show("Dragon Ball Super: Beerus", 2025, &[1]);
        let found = arrival(
            &wanted,
            &[
                torrent("Dragon.Ball.Super.Beerus.S01E08.1080p", "stalledUP", 1.0, 100, 0, 0),
                torrent("Dragon.Ball.Super.Beerus.S01E09.1080p", "downloading", 0.5, 100, 2_000, 50),
                torrent("Dragon.Ball.Super.Beerus.S01E10.1080p", "stalledDL", 0.0, 100, 0, ENDLESS_ETA),
            ],
        )
        .unwrap();
        assert_eq!(found.torrents, 3);
        assert_eq!(found.left, 150);
        assert!((found.progress - 0.5).abs() < 1e-9);
        assert_eq!(found.phase, Phase::Moving);
        assert_eq!(found.eta, Some(50));
        assert_eq!(found.speed, 2_000);
    }

    #[test]
    fn phases_follow_qbittorrent_states() {
        let phase = |state: &str, progress: f64, speed: i64| Phase::of(&torrent("x", state, progress, 1, speed, 1));
        assert_eq!(phase("downloading", 0.2, 0), Phase::Stalled);
        assert_eq!(phase("downloading", 0.2, 9), Phase::Moving);
        assert_eq!(phase("metaDL", 0.0, 0), Phase::Metadata);
        assert_eq!(phase("stoppedDL", 0.3, 0), Phase::Paused);
        assert_eq!(phase("queuedDL", 0.0, 0), Phase::Queued);
        assert_eq!(phase("stalledUP", 1.0, 0), Phase::Done);
        assert_eq!(phase("stoppedUP", 1.0, 0), Phase::Done);
        assert_eq!(phase("missingFiles", 0.4, 0), Phase::Error);
    }

    #[test]
    fn a_finished_download_reads_done_without_an_eta() {
        let found = arrival(&movie("WALL-E", 2008), &[torrent("WALL-E.2008.CRITERION.2160p.BluRay.REMUX", "stalledUP", 1.0, 100, 0, ENDLESS_ETA)]).unwrap();
        assert_eq!(found.phase, Phase::Done);
        assert_eq!(found.eta, None);
        assert_eq!(found.progress, 1.0);
    }

    #[test]
    fn an_alternate_title_matches_too() {
        let mut wanted = movie("Spirited Away", 2001);
        wanted.alternates = vec!["Sen to Chihiro no Kamikakushi".into()];
        assert!(arrival(&wanted, &[torrent("Sen.to.Chihiro.no.Kamikakushi.2001.1080p", "downloading", 0.1, 10, 1, 1)]).is_some());
    }
}
