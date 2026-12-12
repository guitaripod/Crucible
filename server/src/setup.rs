//! `crucible-server setup`: find Plex here, prove it refuses strangers, sign the owner in, keep the server running,
//! pair the first device, and settle ffmpeg and a model. It asks nothing unless told to with `--ask`: the owner points
//! Crucible on their iPhone or iPad at the code it shows, which signs the server in and pairs that device at once, or
//! enters a short code at plex.tv/link when no such device is to hand.

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use crate::brain::{Brain, Listed};
use crate::claim::{asks_plextv, Listener, NotOwner, Owner, OwnerCheck, Scan, Waiting};
use crate::config::{Config, Model, Policy, TorrentClient, DEFAULT_CONTEXT};
use crate::net::{carries_a_key, host_port, model_place, reachable_addresses, ModelPlace};
use crate::pairing::{Pairings, LIFETIME};
use crate::paths::{same_address, write_private, Paths};
use crate::plex::Plex;
use crate::plextv::{Pin as PlexPin, PlexTv};
use crate::store::Store;
use crate::terminal::{ask, confirm, qr};
use crate::{service, tls, tools, torrents};

/// What `setup` may be told instead of asking.
#[derive(Clone, Debug, Default)]
pub struct Options {
    pub plex_url: Option<String>,
    pub token_file: Option<PathBuf>,
    pub model: ModelOptions,
    pub policy: Option<Policy>,
    pub assume_yes: bool,
    pub no_service: bool,
    /// Ask about every choice and sign in at plex.tv/link, instead of taking the defaults and waiting for a scan.
    pub ask: bool,
}

/// What the owner may say about the model instead of being asked: where it is, which one, the file holding the key
/// its service asks for, and its context window when the service does not state one.
#[derive(Clone, Debug, Default)]
pub struct ModelOptions {
    pub url: Option<String>,
    pub name: Option<String>,
    pub key_file: Option<PathBuf>,
    pub context: Option<u32>,
    pub assume_yes: bool,
    /// Take the best model that answers instead of asking which; what a model outside the owner's networks is sent
    /// is still agreed to only with `assume_yes`.
    pub pick_first: bool,
}

impl ModelOptions {
    /// Whether the owner said anything at all, as opposed to asking what is set.
    pub fn says_nothing(&self) -> bool {
        self.url.is_none() && self.name.is_none() && self.key_file.is_none() && self.context.is_none()
    }
}

/// One address to look for a model at: what to call it, where it is, and whether the owner pointed at it, which
/// decides whether its failures are worth printing.
struct ModelHost {
    label: String,
    url: String,
    pointed_at: bool,
}

/// Model servers looked for on this machine, in order.
const MODEL_HOSTS: &[(&str, &str)] =
    &[("llama-swap", "http://127.0.0.1:8081/v1"), ("Ollama", "http://127.0.0.1:11434/v1"), ("LM Studio", "http://127.0.0.1:1234/v1")];
/// Models preferred for summaries when several are offered, best first.
/// A window that holds a whole episode's dialogue with room to think.
const ROOMY: u32 = 32 * 1024;
const PREFERRED: &[&str] = &[
    "groot-19b",
    "gemma4-26b",
    "gemma-4-26b",
    "gemma4:26b",
    "qwen3-30b",
    "qwen3:30b",
    "gemma4-12b",
    "gemma4:12b",
    "gemma3-27b",
    "gemma3:27b",
    "qwen3-14b",
    "qwen3:14b",
    "gemma3-12b",
    "gemma3:12b",
];

/// A stable id for this install, which Plex and plex.tv see as the client.
pub fn client_id(paths: &Paths) -> std::io::Result<String> {
    let file = paths.root.join("client-id");
    if let Ok(id) = std::fs::read_to_string(&file) {
        return Ok(id.trim().to_string());
    }
    let id = uuid::Uuid::new_v4().to_string();
    write_private(&file, id.as_bytes())?;
    Ok(id)
}

pub fn machine_name() -> String {
    std::process::Command::new("hostname")
        .arg("-s")
        .output()
        .ok()
        .map(|output| String::from_utf8_lossy(&output.stdout).trim().to_string())
        .filter(|name| !name.is_empty())
        .unwrap_or_else(|| "Plex server".into())
}

/// The models worth trying, best first: the one asked for alone, else a model the server has loaded with a window
/// for a whole episode's dialogue (the one the owner already runs, kept warm), then the preferred models with such a
/// window, then the preferred ones with a smaller window, then whatever else is listed.
fn candidates(models: &[Listed], wanted: Option<&str>) -> Vec<Listed> {
    if let Some(wanted) = wanted {
        return models.iter().filter(|model| model.id == wanted).cloned().collect();
    }
    let rank = |model: &Listed| {
        let preference = PREFERRED.iter().position(|name| model.id.to_lowercase().contains(name)).unwrap_or(PREFERRED.len());
        let roomy = model.context.unwrap_or(DEFAULT_CONTEXT) >= ROOMY;
        (!(model.loaded && roomy), preference == PREFERRED.len(), !roomy, preference)
    };
    let mut ordered = models.to_vec();
    ordered.sort_by_key(rank);
    ordered
}

/// Whether the model answers a tiny request, giving a model server time to load it; the reason when it does not.
async fn answers(model: &Model, key: Option<&str>) -> Result<(), String> {
    let brain = Brain::with_key(model.clone(), key.map(str::to_string));
    let check = brain.ask_json("Reply with JSON only.", "Reply with {\"ok\": true}", 20);
    match tokio::time::timeout(Duration::from_secs(180), check).await {
        Ok(Ok(_)) => Ok(()),
        Ok(Err(error)) => Err(error.to_string()),
        Err(_) => Err("it did not answer in three minutes".into()),
    }
}

/// An address as it is kept and compared: trimmed, without a trailing slash.
fn tidy(url: &str) -> String {
    url.trim().trim_end_matches('/').to_string()
}

/// The key in the file the owner named.
fn read_key(file: &std::path::Path) -> Result<String, String> {
    let key = std::fs::read_to_string(file).map_err(|error| format!("Could not read {}: {error}", file.display()))?.trim().to_string();
    if key.is_empty() {
        return Err(format!("{} is empty: it should hold the key the model service gave you.", file.display()));
    }
    Ok(key)
}

/// Where to look for a model: the address the owner gave, else the one set before and then the model servers
/// usually found on this machine.
fn model_hosts(previous: Option<&Model>, asked: Option<&str>) -> Vec<ModelHost> {
    if let Some(url) = asked {
        return vec![ModelHost { label: "the model server".into(), url: tidy(url), pointed_at: true }];
    }
    let before = previous.map(|model| ModelHost { label: "the model set before".into(), url: tidy(&model.url), pointed_at: true });
    let usual = MODEL_HOSTS.iter().map(|(label, url)| ModelHost { label: label.to_string(), url: url.to_string(), pointed_at: false });
    let kept = before.as_ref().map(|host| host.url.clone());
    before.into_iter().chain(usual.filter(|host| Some(&host.url) != kept.as_ref())).collect()
}

/// What the owner is told before a model outside their networks is used, and what they agree to; an address that is
/// not https:// is said to carry it unprotected.
pub fn outside_notice(host: &str, url: &str) -> String {
    let unprotected = if url.trim_start().to_lowercase().starts_with("https://") {
        ""
    } else {
        " It will cross the internet unprotected, because the address is not https://."
    };
    format!(
        "{host} is outside your network. To write recaps and answers, Crucible Server will send it the subtitles of episodes \
people here have finished and of the one they are watching up to where they paused, the names of shows and episodes, Plex's \
synopses and cast lists, and the questions they ask. No Plex account, token or file is sent.{unprotected}"
    )
}

/// The entry a listing has for the model called `name`: under exactly that id, else as the last part of a path-like
/// id, since a service may list "models/name" and answer to "name".
fn listed_as<'a>(models: &'a [Listed], name: &str) -> Option<&'a Listed> {
    models.iter().find(|model| model.id == name).or_else(|| models.iter().find(|model| model.id.rsplit('/').next() == Some(name)))
}

/// The model the owner named at this address, with the window the listing states for it; named but unlisted, it is
/// still tried, since a service may list its models under other ids than it answers to.
fn named(models: &[Listed], wanted: &str) -> Listed {
    match listed_as(models, wanted) {
        Some(listed) => Listed { id: wanted.to_string(), ..listed.clone() },
        None => Listed { id: wanted.to_string(), ..Listed::default() },
    }
}

/// Models offered by number at once, best first.
const OFFERED: usize = 9;

/// Asks which of `offered` to use, by its number, with the first as the default; nil for none.
fn choose_model(offered: &[Listed]) -> Option<Listed> {
    println!("Which model should write recaps and answers and do Sports Research?");
    for (index, model) in offered.iter().enumerate() {
        println!("  {} {}", index + 1, model.offered());
    }
    println!("  0 none for now");
    loop {
        let answer = ask("Model", "1");
        match answer.parse::<usize>() {
            Ok(0) => return None,
            Ok(number) if number <= offered.len() => return offered.get(number - 1).cloned(),
            _ => match offered.iter().find(|model| model.id == answer) {
                Some(model) => return Some(model.clone()),
                None => println!("Type a number from 0 to {}.", offered.len()),
            },
        }
    }
}

/// Looks for a model that answers at one address. A model the owner names is taken as named; the one set before at
/// this address is taken again while the address still lists it, and keeps the context window it had unless a new
/// one is stated; otherwise each candidate is asked about, best first.
async fn pick_at(host: &ModelHost, key: Option<&str>, asked_for: Option<&str>, before: Option<&Model>, options: &ModelOptions) -> Option<Model> {
    let probe = Brain::with_key(Model { url: host.url.clone(), name: String::new(), context: DEFAULT_CONTEXT }, key.map(str::to_string));
    let models = match probe.listed().await {
        Ok(models) => models,
        Err(error) => {
            if host.pointed_at {
                println!("{}: {error}.", host.label);
            }
            return None;
        }
    };
    println!("Found {} at {} with {} models.", host.label, host.url, models.len());
    let outside = matches!(model_place(&host.url), ModelPlace::Outside(_));
    let still_listed = before.filter(|model| listed_as(&models, &model.name).is_some()).map(|model| model.name.as_str());
    if let (Some(gone), None, None) = (before, still_listed, asked_for) {
        println!("{} no longer lists {}.", host.label, gone.name);
    }
    let wanted = asked_for.or(still_listed);
    let asks = !(options.assume_yes || options.pick_first || wanted.is_some());
    let mut offered: Vec<Listed> = match wanted {
        Some(wanted) => vec![named(&models, wanted)],
        None if outside => {
            println!("Say which of them to use: add --model to setup, or --name to crucible-server model.");
            return None;
        }
        None => candidates(&models, None).into_iter().take(if asks { OFFERED } else { 4 }).collect(),
    };
    while !offered.is_empty() {
        let candidate = if asks { choose_model(&offered)? } else { offered[0].clone() };
        offered.retain(|model| model.id != candidate.id);
        let window_before = before.filter(|model| model.name == candidate.id).map(|model| model.context);
        let window = options.context.or(candidate.context).or(window_before);
        let model = Model { url: host.url.clone(), name: candidate.id.clone(), context: window.unwrap_or(DEFAULT_CONTEXT) };
        println!("Checking {} (a model can take a few minutes to load)...", candidate.id);
        match answers(&model, key).await {
            Ok(()) => {
                if outside && window.is_none() {
                    println!("{} does not state its context window, so 8K is assumed and long episodes are sampled. State it with --model-context (setup) or --context (model).", host.label);
                }
                return Some(model);
            }
            Err(reason) => println!("{} did not pass the check: {reason}.", candidate.id),
        }
    }
    None
}

/// Chooses the model and files its key. A key travels only to the address it was given for: the one in the file the
/// owner named goes to the address they pointed at or the one set before, never to an address setup merely tries,
/// and otherwise only the key kept for that same address is used. A model outside the owner's networks is used only
/// when the owner agrees to what it is sent: they are asked once per host, so the one set before is not asked about
/// again when `agreed` names its host, and a refusal of one set before ends its use. An address the owner pointed at
/// that fails is an error and changes nothing; with no address given, a model set before is kept when nothing
/// answers.
async fn settle_model(paths: &Paths, previous: Option<&Model>, agreed: Option<&str>, options: &ModelOptions) -> Result<Option<Model>, String> {
    let named_key = match &options.key_file {
        Some(file) => Some(read_key(file)?),
        None => None,
    };
    if named_key.is_some() && options.url.is_none() && previous.is_none() {
        println!("The key that was given is not used, because no address says which model service it is for: add --model-url (setup) or --url (model).");
    }
    let mut refused_the_one_before = false;
    for host in model_hosts(previous, options.url.as_deref()) {
        let before = previous.filter(|model| same_address(&model.url, &host.url));
        let key = key_at(&host, named_key.as_deref(), paths);
        if !host.url.starts_with("http://") && !host.url.starts_with("https://") {
            return Err(format!("{} is not an address: it should start with http:// or https://.", host.url));
        }
        if key.is_some() && !carries_a_key(&host.url) {
            return Err(format!("A key would cross the internet unprotected to {}: use its https:// address.", host.url));
        }
        if let ModelPlace::Outside(outside) = model_place(&host.url) {
            if must_ask(before, agreed, &outside) {
                println!("{}", outside_notice(&outside, &host.url));
                if !(options.assume_yes || confirm("Use it?", false)) {
                    refused_the_one_before |= before.is_some();
                    continue;
                }
            }
        }
        if let Some(model) = pick_at(&host, key.as_deref(), options.name.as_deref(), before, options).await {
            paths.keep_model_key(&model.url, key.as_deref()).map_err(|error| error.to_string())?;
            return Ok(Some(model));
        }
    }
    left_with(paths, options.url.as_deref(), previous, refused_the_one_before)
}

/// Whether the owner must be asked before the model at this outside host is used: always, unless it is the one set
/// before and they already agreed to that host.
fn must_ask(before: Option<&Model>, agreed: Option<&str>, host: &str) -> bool {
    !(before.is_some() && agreed == Some(host))
}

/// The key to use at one address: the one in the file the owner named, only at an address they pointed at or the one
/// set before and never at one setup merely tries; else the key kept for that same address.
fn key_at(host: &ModelHost, named_key: Option<&str>, paths: &Paths) -> Option<String> {
    named_key.filter(|_| host.pointed_at).map(str::to_string).or_else(|| paths.model_key_for(&host.url))
}

/// What the owner is left with when no model was chosen: no model and no kept key when they refused the outside one
/// set before, however they got to the question; an error and no change when an address they pointed at failed; and
/// otherwise the one set before.
fn left_with(paths: &Paths, pointed_at: Option<&str>, previous: Option<&Model>, refused_the_one_before: bool) -> Result<Option<Model>, String> {
    match (pointed_at, previous) {
        (_, Some(model)) if refused_the_one_before => {
            paths.keep_model_key(&model.url, None).map_err(|error| error.to_string())?;
            println!("{} at {} is no longer used, and its key is forgotten.", model.name, model.url);
            Ok(None)
        }
        (Some(url), _) => Err(format!("No model was set from {}; nothing changed.", tidy(url))),
        (None, Some(model)) => {
            println!("Kept {} at {}, which could not be confirmed just now; crucible-server doctor says more.", model.name, model.url);
            Ok(Some(model.clone()))
        }
        (None, None) => Ok(None),
    }
}

/// The window the server at `url` states for `name`, or the one assumed when it states none.
async fn stated_window(url: &str, name: &str, key: Option<&str>) -> u32 {
    let probe = Brain::with_key(Model { url: url.into(), name: name.into(), context: DEFAULT_CONTEXT }, key.map(str::to_string));
    probe.listed().await.ok().map(|models| named(&models, name)).and_then(|listed| listed.context).unwrap_or(DEFAULT_CONTEXT)
}

/// The model `summarize` judges. With an address and a name it is that model, with the key in the named file or the
/// one kept for that address, and an address outside the owner's networks is announced and agreed to first unless it
/// is the one already set. With only a name it is another model of the server that is set; with neither, the model
/// that is set. An address without a name is refused rather than answered by some other server.
pub async fn model_to_judge(
    paths: &Paths,
    url: Option<String>,
    name: Option<String>,
    key_file: Option<&std::path::Path>,
    assume_yes: bool,
) -> Result<Brain, String> {
    let set = Config::load(&paths.config()).ok().and_then(|config| config.usable_model().ok().flatten().cloned());
    let named_key = match key_file {
        Some(file) => Some(read_key(file)?),
        None => None,
    };
    let (url, name, window) = match (url, name, &set) {
        (Some(url), Some(name), _) => (tidy(&url), name, None),
        (Some(_), None, _) => return Err("Say which model at that address with --model.".into()),
        (None, Some(name), Some(set)) => (tidy(&set.url), name, None),
        (None, None, Some(set)) => (tidy(&set.url), set.name.clone(), Some(set.context)),
        (None, _, None) => return Err("Give --model-url and --model, or set a model first with crucible-server model.".into()),
    };
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err(format!("{url} is not an address: it should start with http:// or https://."));
    }
    let key = named_key.or_else(|| paths.model_key_for(&url));
    if key.is_some() && !carries_a_key(&url) {
        return Err(format!("A key would cross the internet unprotected to {url}: use its https:// address."));
    }
    let already_agreed = set.as_ref().is_some_and(|set| same_address(&set.url, &url));
    if let (ModelPlace::Outside(host), false) = (model_place(&url), already_agreed) {
        println!("{}", outside_notice(&host, &url));
        if !(assume_yes || confirm("Use it?", false)) {
            return Err("Nothing was sent.".into());
        }
    }
    let context = match window {
        Some(window) => window,
        None => stated_window(&url, &name, key.as_deref()).await,
    };
    Ok(Brain::with_key(Model { url, name, context }, key))
}

/// One line saying where a model is, for the owner.
fn described(model: &Model, has_key: bool) -> String {
    match model_place(&model.url) {
        ModelPlace::Own => format!("{} at {}", model.name, model.url),
        ModelPlace::Outside(host) => {
            format!("{} at {} (outside your network, at {host}{})", model.name, model.url, if has_key { ", with your key" } else { "" })
        }
    }
}

/// `crucible-server model`: says what is set and whether it answers, or changes the model, its key or its window
/// without signing in to Plex again, then restarts the service so it takes effect.
pub async fn model(paths: &Paths, options: ModelOptions, off: bool) -> Result<(), String> {
    let mut config = Config::load_set_up(&paths.config())?;
    if off {
        if let Some(model) = &config.model {
            paths.keep_model_key(&model.url, None).map_err(|error| error.to_string())?;
        }
        config.use_model(None);
        config.save(&paths.config()).map_err(|error| error.to_string())?;
        println!("Model: none. Skips still work; recaps and answers are off.");
        return restart_for_the_change();
    }
    if options.says_nothing() {
        return show_model(paths, &config).await;
    }
    let previous = config.model.clone();
    let mut pointed = options.clone();
    pointed.url = pointed.url.or_else(|| previous.as_ref().map(|model| model.url.clone()));
    if pointed.url.is_none() {
        return Err("No model is set yet: say where one is with --url, such as http://127.0.0.1:11434/v1 for Ollama.".into());
    }
    let settled = settle_model(paths, previous.as_ref(), config.model_agreed.as_deref(), &pointed).await?;
    match &settled {
        Some(model) => println!("Model: {}.", described(model, paths.model_key_for(&model.url).is_some())),
        None => println!("Model: none. Skips still work; recaps and answers are off."),
    }
    config.use_model(settled);
    config.save(&paths.config()).map_err(|error| error.to_string())?;
    restart_for_the_change()
}

/// What the owner may say about qBittorrent: where it is, who signs in, the file holding the password, or to stop or
/// start reading it.
#[derive(Clone, Debug, Default)]
pub struct DownloadsOptions {
    pub url: Option<String>,
    pub username: Option<String>,
    pub password_file: Option<PathBuf>,
    pub auto: bool,
    pub off: bool,
    pub on: bool,
}

/// `crucible-server downloads`: says what qBittorrent the server finds, or links the one the owner names, checking that
/// it answers and lets the server in before keeping it.
pub async fn downloads(paths: &Paths, options: DownloadsOptions) -> Result<(), String> {
    let mut config = Config::load_set_up(&paths.config())?;
    let kept = config.torrents.clone();
    if options.off {
        config.torrents = Some(TorrentClient { on: false, ..kept.unwrap_or(TorrentClient { on: false, url: String::new(), username: None }) });
        config.save(&paths.config()).map_err(|error| error.to_string())?;
        println!("Request downloads: off. Requests show what Seerr says alone.");
        return restart_for_the_change();
    }
    let password_kept = std::fs::read_to_string(paths.torrent_password()).ok().map(|password| password.trim().to_string());
    if options.url.is_none() && options.username.is_none() && options.password_file.is_none() && !options.auto && !options.on {
        let (status, _) = torrents::look(kept.as_ref(), password_kept).await;
        println!("Request downloads: {}", status.line());
        return Ok(());
    }
    let username = options.username.clone().filter(|name| !name.is_empty());
    let mut client = TorrentClient {
        on: true,
        url: if options.auto {
            String::new()
        } else {
            options.url.clone().map(|url| tidy(&url)).or(kept.as_ref().map(|kept| kept.url.clone())).unwrap_or_default()
        },
        username: if options.auto { None } else { username.clone().or(kept.as_ref().and_then(|kept| kept.username.clone())) },
    };
    if client.username.is_some() && client.url.is_empty() {
        client.url = PROBED_FIRST.into();
    }
    let password = match (&options.password_file, &username) {
        (Some(file), _) => Some(read_key(file)?),
        (None, Some(name)) => Some(crate::terminal::secret(&format!("Password for {name}:"))),
        (None, None) => password_kept.filter(|_| client.username.is_some()),
    };
    let (status, _) = torrents::look(Some(&client), password.clone()).await;
    println!("Request downloads: {}", status.line());
    if !status.works() {
        return Err("Nothing was changed.".into());
    }
    match (&client.username, &password) {
        (Some(_), Some(password)) => write_private(&paths.torrent_password(), password.as_bytes()).map_err(|error| error.to_string())?,
        _ => {
            let _ = std::fs::remove_file(paths.torrent_password());
        }
    }
    config.torrents = if client.url.is_empty() && client.username.is_none() { None } else { Some(client) };
    config.save(&paths.config()).map_err(|error| error.to_string())?;
    restart_for_the_change()
}

/// Where a qBittorrent named only by its user is looked for: its Web UI's own default port on this computer.
const PROBED_FIRST: &str = "http://127.0.0.1:8080";

/// Says which model is set and asks it a tiny question, since a server can list a model it cannot run. A model
/// outside the owner's networks that was never agreed to is named as unused and not asked anything.
async fn show_model(paths: &Paths, config: &Config) -> Result<(), String> {
    let model = match config.usable_model() {
        Ok(Some(model)) => model,
        Ok(None) => {
            println!("Model: none. Set one with crucible-server model --url, such as http://127.0.0.1:11434/v1 for Ollama.");
            return Ok(());
        }
        Err(unused) => {
            println!("Model: not used, because {unused}.");
            return Ok(());
        }
    };
    let key = paths.model_key_for(&model.url);
    println!("Model: {}, {}K window.", described(model, key.is_some()), model.context / 1024);
    println!("Asking it (a model can take a few minutes to load)...");
    match answers(model, key.as_deref()).await {
        Ok(()) => println!("It answers."),
        Err(reason) => println!("It does not answer: {reason}."),
    }
    Ok(())
}

/// Restarts the service so a changed model takes effect, or says to when this user runs none.
fn restart_for_the_change() -> Result<(), String> {
    match service::restart() {
        Ok(true) => println!("Crucible Server restarted with the change."),
        Ok(false) => println!("Restart Crucible Server (or its container) for the change to take effect."),
        Err(error) => println!("Could not restart the service ({error}); restart Crucible Server for the change to take effect."),
    }
    Ok(())
}

pub async fn run(paths: &Paths, options: Options) -> Result<(), String> {
    paths.ensure().map_err(|error| format!("Could not create {}: {error}", paths.root.display()))?;
    println!("Crucible Server {}", env!("CARGO_PKG_VERSION"));
    step(1, "Plex on this computer");
    let client = client_id(paths).map_err(|error| error.to_string())?;
    let mut config = Config::load(&paths.config()).unwrap_or_else(|_| Config::new(&machine_name()));
    if let Some(url) = options.plex_url.clone() {
        config.plex_url = url;
    }

    let plex = Plex::new(&config.plex_url, &client);
    let (machine, version) =
        plex.identity().await.map_err(|error| format!("{error}\nIs Plex Media Server running on this computer? Point to it with --plex-url."))?;
    if !plex.refuses_strangers().await.map_err(|error| error.to_string())? {
        return Err("Plex lets this network in without signing in, so anyone here could read your library through Crucible Server.\n\
Turn it off in Plex: Settings, Network, \"List of IP addresses and networks that are allowed without auth\", then run setup again."
            .into());
    }
    println!("Plex Media Server {version} answers here and asks everyone to sign in.");

    step(2, "Your Plex account");
    let identity = tls::load_or_create(paths, &config.name).map_err(|error| error.to_string())?;
    let store = Arc::new(Store::open(&paths.database()).map_err(|error| error.to_string())?);
    let check = asks_plextv(&client, &machine);
    let signed_in = sign_owner_in(paths, &options, &config, &machine, &identity.fingerprint, store.clone(), check, &client).await?;
    let owner = signed_in.owner;
    write_private(&paths.plex_token(), owner.token.as_bytes()).map_err(|error| error.to_string())?;
    config.machine_identifier = machine.clone();
    config.owner = owner.username.clone();
    config.name = if owner.server_name.is_empty() { config.name } else { owner.server_name.clone() };
    println!("Signed in as {}. Found \"{}\" (Plex Media Server {version}) on this computer.", owner.username, config.name);

    step(3, "Who may use it");
    config.policy = match options.policy {
        Some(policy) => policy,
        None if options.assume_yes || !options.ask => config.policy,
        None => match ask("Who may use Crucible Server? 1 only me, 2 my Plex Home, 3 everyone the server is shared with", "2").as_str() {
            "1" => Policy::OnlyMe,
            "3" => Policy::Everyone,
            _ => Policy::MyPlexHome,
        },
    };
    println!("{}", policy_line(config.policy));

    let Some(device) = signed_in.paired else {
        step(4, "Skips and recaps");
        settle_extras(paths, &mut config, &options).await;
        config.save(&paths.config()).map_err(|error| error.to_string())?;
        step(5, "Running and pairing");
        keep_running(paths, &options);
        return show_pairing(&config, &identity.fingerprint, &store);
    };

    config.save(&paths.config()).map_err(|error| error.to_string())?;
    step(4, "Running");
    keep_running(paths, &options);
    println!("{device} is paired.");
    step(5, "Skips and recaps");
    let model_before = config.model.clone();
    settle_extras(paths, &mut config, &options).await;
    if config.model != model_before {
        config.save(&paths.config()).map_err(|error| error.to_string())?;
        if !options.no_service {
            restart_for_the_change()?;
        }
    }
    println!(
        "\nAll set. Crucible on {device} is ready, and you can close this window.\nAnother device: Crucible on it finds this one, or run crucible-server pair."
    );
    Ok(())
}

/// The owner once setup knows them, and the device their scan paired, when a scan is how they signed in.
struct SignedIn {
    owner: Owner,
    paired: Option<String>,
}

/// One line saying who the owner's policy lets in.
fn policy_line(policy: Policy) -> &'static str {
    match policy {
        Policy::OnlyMe => "Only you may use it.",
        Policy::MyPlexHome => "You and the people in your Plex Home may use it (change it with setup --policy).",
        Policy::Everyone => "Everyone the Plex server is shared with may use it.",
    }
}

/// Signs the owner in: with the token in the file they named; else, unless they asked to be asked, with the token
/// kept from an earlier setup while plex.tv still takes it, or by the first scan or the browser code shown beside it;
/// else at plex.tv/link.
#[allow(clippy::too_many_arguments)]
async fn sign_owner_in(
    paths: &Paths,
    options: &Options,
    config: &Config,
    machine: &str,
    fingerprint: &str,
    store: Arc<Store>,
    check: OwnerCheck,
    client: &str,
) -> Result<SignedIn, String> {
    if let Some(file) = &options.token_file {
        let token = std::fs::read_to_string(file).map_err(|error| format!("Could not read {}: {error}", file.display()))?.trim().to_string();
        return Ok(SignedIn { owner: owner_of(&check, token).await?, paired: None });
    }
    if !options.ask {
        let kept = std::fs::read_to_string(paths.plex_token()).ok().map(|token| token.trim().to_string()).filter(|token| !token.is_empty());
        if let (Some(token), true) = (kept, config.machine_identifier == machine) {
            if let Ok(owner) = check(token).await {
                println!("Still signed in from the last setup.");
                return Ok(SignedIn { owner, paired: None });
            }
        }
        match first_scan(paths, config, machine, fingerprint, store, check.clone(), client).await {
            FirstScan::Paired(owner, device) => return Ok(SignedIn { owner, paired: Some(device) }),
            FirstScan::Browser(token) => return Ok(SignedIn { owner: owner_of(&check, token).await?, paired: None }),
            FirstScan::Unavailable(reason) => println!("{reason}"),
        }
    }
    Ok(SignedIn { owner: owner_of(&check, sign_in(client).await?).await?, paired: None })
}

/// The owner a token belongs to, or why setup cannot go on with it.
async fn owner_of(check: &OwnerCheck, token: String) -> Result<Owner, String> {
    check(token).await.map_err(|reason| match reason {
        NotOwner::Another(username) => format!("Signed in as {username}, but the Plex server on this computer belongs to another account."),
        NotOwner::Unknown(reason) => reason,
    })
}

/// How waiting for the first scan ended.
enum FirstScan {
    /// The owner's device scanned the code: they are signed in and it is paired.
    Paired(Owner, String),
    /// The owner entered the browser code instead; this is their token.
    Browser(String),
    /// Nothing could wait for a scan here, and why.
    Unavailable(String),
}

/// Shows the code for the owner's iPhone or iPad with the browser code beside it, and waits for whichever is used
/// first, showing fresh codes as they run out. See `claim` for what a scan does.
async fn first_scan(paths: &Paths, config: &Config, machine: &str, fingerprint: &str, store: Arc<Store>, check: OwnerCheck, client: &str) -> FirstScan {
    let hosts: Vec<String> = reachable_addresses().into_iter().map(|ip| host_port(ip, config.port)).collect();
    if hosts.is_empty() {
        return FirstScan::Unavailable("This computer has no address on a home network or tailnet for a device to reach yet.".into());
    }
    let (waiting, scans) = Waiting::new(fingerprint, &config.name, machine, config.port, store, check);
    let mut listener = match Listener::open(paths, waiting, scans).await {
        Ok(listener) => listener,
        Err(reason) => return FirstScan::Unavailable(format!("{reason}.")),
    };
    let plextv = PlexTv::new(client);
    let outcome = loop {
        let shown = listener.show();
        let pin = plextv.create_pin().await.ok();
        println!("\nOn your iPhone or iPad, open Crucible, tap Set Up on the Crucible Server card, then Scan, and point it at this:\n");
        println!("{}", qr(&shown.link(&config.name, &hosts, fingerprint)));
        println!("Or type these letters there: {}", shown.code);
        if let Some(pin) = &pin {
            println!("\nNo iPhone or iPad to hand? Open https://plex.tv/link in a browser and enter  {}", pin.code);
        }
        println!("\nWaiting...");
        match heard(&mut listener, &plextv, pin.as_ref()).await {
            Some(outcome) => break outcome,
            None => println!("Those codes ran out. Here are new ones."),
        }
    };
    listener.close().await;
    outcome
}

/// Waits on the codes now shown: the outcome once the owner used one, or nil when they ran out and new ones are due.
/// A scan that was refused says why and asks for new codes at once, since it spent the one it used.
async fn heard(listener: &mut Listener, plextv: &PlexTv, pin: Option<&PlexPin>) -> Option<FirstScan> {
    let runs_out = tokio::time::sleep(LIFETIME);
    tokio::pin!(runs_out);
    let mut poll = tokio::time::interval(Duration::from_secs(2));
    loop {
        tokio::select! {
            scan = listener.scans.recv() => match scan {
                Some(Scan::Claimed { owner, device }) => return Some(FirstScan::Paired(owner, device)),
                Some(Scan::Refused(NotOwner::Another(username))) => {
                    println!("That device is signed in to Plex as {username}, and the Plex server on this computer belongs to another account.");
                    return None;
                }
                Some(Scan::Refused(NotOwner::Unknown(reason))) => {
                    println!("plex.tv could not say whose device that was ({reason}).");
                    return None;
                }
                Some(Scan::Unnamed) => println!("That Crucible is too old to sign in by scanning. Update it, or use the browser code."),
                None => return Some(FirstScan::Unavailable("The listener for the scan stopped.".into())),
            },
            _ = poll.tick() => {
                let Some(pin) = pin else { continue };
                if let Ok(PlexPin { auth_token: Some(token), .. }) = plextv.check_pin(pin.id).await {
                    if !token.is_empty() {
                        return Some(FirstScan::Browser(token));
                    }
                }
            }
            _ = &mut runs_out => return None,
        }
    }
}

/// ffmpeg and the model, which add to a server that already works without them.
async fn settle_extras(paths: &Paths, config: &mut Config, options: &Options) {
    settle_ffmpeg(options.assume_yes || !options.ask);
    let model_options = ModelOptions {
        assume_yes: options.assume_yes || options.model.assume_yes,
        pick_first: !options.ask || options.model.pick_first,
        ..options.model.clone()
    };
    match settle_model(paths, config.model.as_ref(), config.model_agreed.as_deref(), &model_options).await {
        Ok(model) => config.use_model(model),
        Err(reason) => println!("{reason}"),
    }
    match &config.model {
        Some(model) => println!("Model: {}.", described(model, paths.model_key_for(&model.url).is_some())),
        None => println!("Model: none yet. Skips work now; recaps and answers start once a model is set (crucible-server model --url)."),
    }
    let password = std::fs::read_to_string(paths.torrent_password()).ok().map(|password| password.trim().to_string());
    let (status, _) = torrents::look(config.torrents.as_ref(), password).await;
    println!("Request downloads: {}", status.line());
}

/// Installs the service that keeps Crucible Server running, unless the owner runs `serve` themselves.
fn keep_running(paths: &Paths, options: &Options) {
    if options.no_service {
        println!("No service was installed: run `crucible-server serve` yourself.");
        return;
    }
    if options.assume_yes || !options.ask || confirm("Keep Crucible Server running after you log out?", true) {
        match service::install(&paths.root, &paths.log()) {
            Ok(at) => println!("Running as a service ({}).", at.display()),
            Err(error) => println!("Could not install the service ({error}); run `crucible-server serve` yourself."),
        }
    }
}

/// A heading for one of setup's five steps.
fn step(number: u8, title: &str) {
    println!("\n[{number}/5] {title}");
}

/// Makes sure ffmpeg is here, offering to install it with the system's package manager: without it skips keep Plex's
/// rougher marks and recaps cannot read subtitles.
fn settle_ffmpeg(assume_yes: bool) {
    if tools::has_ffmpeg() {
        println!("ffmpeg is installed, so skips land on the picture's own cuts.");
        return;
    }
    println!("ffmpeg is missing. With it, skips land exactly where an intro starts and ends, and recaps can read subtitles.");
    let Some(command) = tools::ffmpeg_install_command() else {
        println!("Install ffmpeg with your package manager, then run crucible-server doctor to check.");
        return;
    };
    let shown = command.join(" ");
    if assume_yes || confirm(&format!("Install it now ({shown})?"), true) {
        if tools::run_in_terminal(&command) && tools::has_ffmpeg() {
            println!("ffmpeg is installed.");
        } else {
            println!("ffmpeg did not install. Run {shown} yourself, then crucible-server doctor.");
        }
    } else {
        println!("Later: {shown}");
    }
}

async fn sign_in(client: &str) -> Result<String, String> {
    let plextv = PlexTv::new(client);
    let pin = plextv.create_pin().await.map_err(|error| error.to_string())?;
    println!("Sign in to Plex: open https://plex.tv/link and enter the code\n\n    {}\n", pin.code);
    tools::open_in_browser("https://plex.tv/link");
    println!("Waiting for the code to be entered...");
    for _ in 0..300 {
        tokio::time::sleep(Duration::from_secs(2)).await;
        if let Ok(checked) = plextv.check_pin(pin.id).await {
            if let Some(token) = checked.auth_token.filter(|token| !token.is_empty()) {
                return Ok(token);
            }
        }
    }
    Err("The code expired before it was entered. Run setup again.".into())
}

/// Prints the QR code and the typed code for pairing a device.
pub fn show_pairing(config: &Config, fingerprint: &str, store: &Store) -> Result<(), String> {
    let shown = Pairings::open_for_server(store).map_err(|error| error.to_string())?;
    let hosts: Vec<String> = reachable_addresses().into_iter().map(|ip| host_port(ip, config.port)).collect();
    if hosts.is_empty() {
        return Err("This computer has no address on a home network or tailnet for a device to reach.".into());
    }
    println!("\nScan this with the Camera on your iPhone or iPad, or in Crucible (Settings, Crucible Server, Pair):\n");
    println!("{}", qr(&shown.link(&config.name, &hosts, fingerprint)));
    println!("Or type: {}   (works once, for 10 minutes; new one: crucible-server pair)", shown.code);
    println!("Address: {}", hosts.join(", "));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::brain::testing;

    fn pointed(url: &str, name: &str) -> ModelOptions {
        ModelOptions { url: Some(url.into()), name: Some(name.into()), ..ModelOptions::default() }
    }

    fn keys_received(service: &testing::Service) -> Vec<Option<String>> {
        service.received.lock().unwrap().iter().map(|request| request.key.clone()).collect()
    }

    #[tokio::test]
    async fn a_kept_key_travels_only_to_the_address_it_was_kept_for() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let first = testing::open(&["writer"]).await;
        let second = testing::open(&["writer"]).await;
        let key_file = dir.path().join("given-key");
        std::fs::write(&key_file, "sk-first\n").unwrap();

        let with_file = ModelOptions { key_file: Some(key_file), ..pointed(&format!("{}/", first.url), "writer") };
        let set = settle_model(&paths, None, None, &with_file).await.unwrap().unwrap();
        assert_eq!(set, Model { url: first.url.clone(), name: "writer".into(), context: 131_072 });
        assert_eq!(paths.model_key_for(&first.url).as_deref(), Some("sk-first"));
        assert_eq!(paths.model_key_for(&second.url), None);
        assert!(keys_received(&first).iter().all(|key| key.as_deref() == Some("sk-first")));

        let again = settle_model(&paths, Some(&set), None, &ModelOptions::default()).await.unwrap().unwrap();
        assert_eq!(again, set);
        assert!(keys_received(&first).iter().all(|key| key.as_deref() == Some("sk-first")));

        let moved = settle_model(&paths, Some(&set), None, &pointed(&second.url, "writer")).await.unwrap().unwrap();
        assert_eq!(moved.url, second.url);
        assert!(!keys_received(&second).is_empty() && keys_received(&second).iter().all(Option::is_none));
        assert_eq!(paths.model_key_for(&first.url), None);
        assert_eq!(paths.model_key_for(&second.url), None);
    }

    #[tokio::test]
    async fn a_key_kept_for_one_address_is_not_sent_to_another_the_config_names() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let edited_to = testing::open(&["writer"]).await;
        paths.keep_model_key("https://openrouter.ai/api/v1", Some("sk-kept")).unwrap();
        let brain = Brain::with_stored_key(Model { url: edited_to.url.clone(), name: "writer".into(), context: 8192 }, &paths);
        assert!(!brain.sends_key());
        assert!(brain.ask_json("s", "u", 20).await.is_ok());
        assert!(keys_received(&edited_to).iter().all(Option::is_none));
    }

    #[tokio::test]
    async fn an_address_that_fails_changes_nothing_and_a_key_never_goes_out_in_the_clear() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let previous = Model { url: "http://127.0.0.1:9/v1".into(), name: "writer".into(), context: 8192 };
        paths.keep_model_key(&previous.url, Some("sk-kept")).unwrap();

        let unreachable = settle_model(&paths, Some(&previous), None, &pointed("http://127.0.0.1:9/v1", "writer")).await;
        assert!(unreachable.unwrap_err().contains("nothing changed"));
        assert_eq!(paths.model_key_for(&previous.url).as_deref(), Some("sk-kept"));

        let key_file = dir.path().join("given-key");
        std::fs::write(&key_file, "sk-new").unwrap();
        let in_the_clear = ModelOptions { key_file: Some(key_file.clone()), ..pointed("http://models.example.com/v1", "writer") };
        assert!(settle_model(&paths, None, None, &in_the_clear).await.unwrap_err().contains("https://"));

        let not_an_address = settle_model(&paths, None, None, &pointed("models.example.com/v1", "writer")).await;
        assert!(not_an_address.unwrap_err().contains("not an address"));

        std::fs::write(&key_file, " \n").unwrap();
        let empty = ModelOptions { key_file: Some(key_file), ..pointed("https://models.example.com/v1", "writer") };
        assert!(settle_model(&paths, None, None, &empty).await.unwrap_err().contains("is empty"));
        assert_eq!(paths.model_key_for(&previous.url).as_deref(), Some("sk-kept"));
    }

    #[tokio::test]
    async fn a_model_set_before_is_looked_for_first_and_keeps_its_window() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let gone = Model { url: "http://127.0.0.1:9/v1".into(), name: "writer".into(), context: 8192 };
        let hosts = model_hosts(Some(&gone), None);
        assert_eq!(hosts[0].url, gone.url);
        assert!(hosts[0].pointed_at && hosts[1..].iter().all(|host| !host.pointed_at && host.url != gone.url));
        let asked: Vec<String> = model_hosts(Some(&gone), Some("https://openrouter.ai/api/v1/")).into_iter().map(|host| host.url).collect();
        assert_eq!(asked, vec!["https://openrouter.ai/api/v1"]);

        let silent_about_windows = testing::start_listing(serde_json::json!({"data": [{"id": "writer"}]})).await;
        let stated = ModelOptions { context: Some(200_000), ..pointed(&silent_about_windows.url, "writer") };
        let set = settle_model(&paths, None, None, &stated).await.unwrap().unwrap();
        assert_eq!(set.context, 200_000);
        let key_only = ModelOptions { url: Some(set.url.clone()), ..ModelOptions::default() };
        assert_eq!(settle_model(&paths, Some(&set), None, &key_only).await.unwrap().unwrap().context, 200_000);
        let other_model = settle_model(&paths, Some(&set), None, &pointed(&set.url, "another")).await.unwrap().unwrap();
        assert_eq!(other_model.context, DEFAULT_CONTEXT);
    }

    #[tokio::test]
    async fn the_model_to_judge_is_the_one_named_and_never_another_server_with_its_key() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let set_one = testing::open(&["writer"]).await;
        let typed = testing::open(&["judge"]).await;
        let mut config = Config::new("test");
        config.use_model(Some(Model { url: set_one.url.clone(), name: "writer".into(), context: 65_536 }));
        config.save(&paths.config()).unwrap();
        paths.keep_model_key(&set_one.url, Some("sk-set")).unwrap();
        let key_file = dir.path().join("typed-key");
        std::fs::write(&key_file, "sk-typed").unwrap();

        let unnamed = model_to_judge(&paths, Some(typed.url.clone()), None, Some(&key_file), true).await;
        assert!(unnamed.err().unwrap().contains("--model"));
        assert!(keys_received(&set_one).is_empty() && keys_received(&typed).is_empty());

        let judged = model_to_judge(&paths, Some(typed.url.clone()), Some("judge".into()), Some(&key_file), true).await.unwrap();
        assert_eq!(judged.model, Model { url: typed.url.clone(), name: "judge".into(), context: 131_072 });
        assert!(judged.ask_json("s", "u", 20).await.is_ok());
        assert!(keys_received(&typed).iter().all(|key| key.as_deref() == Some("sk-typed")));
        assert!(keys_received(&set_one).is_empty());

        let other_server_no_key = model_to_judge(&paths, Some(typed.url.clone()), Some("judge".into()), None, true).await.unwrap();
        assert!(!other_server_no_key.sends_key());

        let the_set_one = model_to_judge(&paths, None, None, None, false).await.unwrap();
        assert_eq!(the_set_one.model.context, 65_536);
        assert!(the_set_one.ask_json("s", "u", 20).await.is_ok());
        assert!(keys_received(&set_one).iter().all(|key| key.as_deref() == Some("sk-set")));

        let its_sibling = model_to_judge(&paths, None, Some("sibling".into()), None, false).await.unwrap();
        assert_eq!((its_sibling.model.url.as_str(), its_sibling.model.name.as_str()), (set_one.url.as_str(), "sibling"));

        let in_the_clear = model_to_judge(&paths, Some("http://models.example.com/v1".into()), Some("m".into()), Some(&key_file), true).await;
        assert!(in_the_clear.err().unwrap().contains("https://"));
        let nothing_set = Paths::at(&dir.path().join("empty"));
        assert!(model_to_judge(&nothing_set, None, None, None, true).await.err().unwrap().contains("crucible-server model"));
    }

    #[test]
    fn the_owner_is_asked_once_for_each_outside_host() {
        let set = Model { url: "https://openrouter.ai/api/v1".into(), name: "writer".into(), context: 8192 };
        assert!(must_ask(None, None, "openrouter.ai"));
        assert!(must_ask(None, Some("openrouter.ai"), "openrouter.ai"));
        assert!(must_ask(Some(&set), None, "openrouter.ai"));
        assert!(must_ask(Some(&set), Some("other.example"), "openrouter.ai"));
        assert!(!must_ask(Some(&set), Some("openrouter.ai"), "openrouter.ai"));
    }

    #[test]
    fn refusing_the_outside_model_set_before_ends_its_use_and_forgets_its_key() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let outside = Model { url: "https://models.example.invalid/v1".into(), name: "writer".into(), context: 8192 };
        assert!(matches!(model_place(&model_hosts(Some(&outside), None)[0].url), ModelPlace::Outside(_)));

        paths.keep_model_key(&outside.url, Some("sk-kept")).unwrap();
        assert_eq!(left_with(&paths, None, Some(&outside), false).unwrap(), Some(outside.clone()));
        assert_eq!(paths.model_key_for(&outside.url).as_deref(), Some("sk-kept"));

        assert_eq!(left_with(&paths, None, Some(&outside), true).unwrap(), None);
        assert_eq!(paths.model_key_for(&outside.url), None);

        paths.keep_model_key(&outside.url, Some("sk-kept")).unwrap();
        assert_eq!(left_with(&paths, Some(&outside.url), Some(&outside), true).unwrap(), None);
        assert_eq!(paths.model_key_for(&outside.url), None);

        paths.keep_model_key(&outside.url, Some("sk-kept")).unwrap();
        assert!(left_with(&paths, Some("https://other.example/v1/"), Some(&outside), false).unwrap_err().contains("https://other.example/v1;"));
        assert_eq!(paths.model_key_for(&outside.url).as_deref(), Some("sk-kept"));
        assert_eq!(left_with(&paths, None, None, false).unwrap(), None);
    }

    #[tokio::test]
    async fn a_key_from_a_file_goes_only_to_an_address_the_owner_pointed_at() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let key_file = dir.path().join("given-key");
        std::fs::write(&key_file, "sk-given").unwrap();

        let no_address = ModelOptions { key_file: Some(key_file.clone()), ..ModelOptions::default() };

        let host = |pointed_at: bool| ModelHost { label: "a model server".into(), url: "http://127.0.0.1:9/v1".into(), pointed_at };
        assert_eq!(key_at(&host(false), Some("sk-given"), &paths), None);
        assert_eq!(key_at(&host(true), Some("sk-given"), &paths).as_deref(), Some("sk-given"));
        paths.keep_model_key("http://127.0.0.1:9/v1", Some("sk-kept-here")).unwrap();
        assert_eq!(key_at(&host(false), Some("sk-given"), &paths).as_deref(), Some("sk-kept-here"));
        assert!(model_hosts(None, None).iter().all(|usual| !usual.pointed_at));
        paths.keep_model_key("http://127.0.0.1:9/v1", None).unwrap();

        let before = testing::open(&["writer"]).await;
        let previous = Model { url: before.url.clone(), name: "writer".into(), context: 131_072 };
        let rekeyed = settle_model(&paths, Some(&previous), None, &no_address).await.unwrap().unwrap();
        assert_eq!(rekeyed, previous);
        assert!(keys_received(&before).iter().all(|key| key.as_deref() == Some("sk-given")));
        assert_eq!(paths.model_key_for(&before.url).as_deref(), Some("sk-given"));
    }

    #[tokio::test]
    async fn a_model_the_server_no_longer_lists_gives_way_to_the_ones_it_does() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::at(dir.path());
        let server = testing::open(&["qwen3-30b-a3b"]).await;
        let removed = Model { url: server.url.clone(), name: "gemma4-26b-a4b-gguf".into(), context: 8192 };
        let agreeing = ModelOptions { url: Some(server.url.clone()), assume_yes: true, ..ModelOptions::default() };
        let chosen = settle_model(&paths, Some(&removed), None, &agreeing).await.unwrap().unwrap();
        assert_eq!(chosen.name, "qwen3-30b-a3b");

        let both = vec![
            Listed { id: "vendor/writer".into(), context: Some(8_192), ..Listed::default() },
            Listed { id: "writer".into(), context: Some(131_072), ..Listed::default() },
        ];
        assert_eq!(named(&both, "writer").context, Some(131_072));
        assert_eq!(listed_as(&both[..1], "writer").map(|listed| listed.id.as_str()), Some("vendor/writer"));
    }

    #[test]
    fn says_plainly_what_leaves_for_a_model_outside_and_names_an_unlisted_model_anyway() {
        let notice = outside_notice("openrouter.ai", "https://openrouter.ai/api/v1");
        assert!(notice.contains("openrouter.ai is outside your network") && notice.contains("subtitles") && notice.contains("No Plex account"));
        assert!(notice.contains("the one they are watching up to where they paused") && notice.contains("names of shows and episodes"));
        assert!(!notice.contains("unprotected") && outside_notice("8.8.8.8", "http://8.8.8.8/v1").contains("cross the internet unprotected"));
        let listed = vec![Listed { id: "models/gemini-flash".into(), context: Some(1_048_576), ..Listed::default() }];
        assert_eq!(named(&listed, "gemini-flash"), Listed { id: "gemini-flash".into(), context: Some(1_048_576), ..Listed::default() });
        assert_eq!(named(&listed, "elsewhere"), Listed { id: "elsewhere".into(), ..Listed::default() });
        let outside = Model { url: "https://openrouter.ai/api/v1".into(), name: "m".into(), context: 8192 };
        assert_eq!(described(&outside, true), "m at https://openrouter.ai/api/v1 (outside your network, at openrouter.ai, with your key)");
        assert_eq!(described(&Model { url: "http://127.0.0.1:8081/v1".into(), ..outside }, false), "m at http://127.0.0.1:8081/v1");
    }

    #[test]
    fn tries_good_summary_models_with_room_for_an_episode_first() {
        let listed = |id: &str, context: Option<u32>| Listed { id: id.into(), context, ..Listed::default() };
        let models = vec![listed("flint", Some(262_144)), listed("gemma4-26b-a4b-gguf", Some(8_192)), listed("qwen3-30b-a3b", Some(131_072))];
        let order: Vec<String> = candidates(&models, None).into_iter().map(|m| m.id).collect();
        assert_eq!(order, vec!["qwen3-30b-a3b", "gemma4-26b-a4b-gguf", "flint"]);
        assert_eq!(candidates(&models, Some("flint")).len(), 1);
        assert!(candidates(&models, Some("missing")).is_empty());
    }

    #[test]
    fn offers_the_model_the_owner_already_runs_first() {
        let listed = |id: &str, context: u32, loaded: bool| Listed { id: id.into(), context: Some(context), loaded, ..Listed::default() };
        let models = vec![
            listed("groot-19b-a3b-nvfp4", 262_144, false),
            listed("gpulens-helper", 4_096, true),
            listed("nemotron-3.5-bolt-74b-a9b-24gb-abliterated-gguf", 262_144, true),
        ];
        let order: Vec<String> = candidates(&models, None).into_iter().map(|m| m.id).collect();
        assert_eq!(order, vec!["nemotron-3.5-bolt-74b-a9b-24gb-abliterated-gguf", "groot-19b-a3b-nvfp4", "gpulens-helper"]);
    }
}
