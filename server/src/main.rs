use std::path::PathBuf;
use std::process::ExitCode;

use clap::{Args, Parser, Subcommand, ValueEnum};

use crucible_server::brain::Brain;
use crucible_server::config::{Config, Policy};
use crucible_server::dialogue;
use crucible_server::find::Finder;
use crucible_server::paths::Paths;
use crucible_server::plex::Plex;
use crucible_server::recap::{write_summary, SummarySource, Writer};
use crucible_server::store::Store;
use crucible_server::subtitles::{Origin, Subtitler};
use crucible_server::transcripts::Transcripts;
use crucible_server::{doctor, serve, service, setup, sports, tls};

/// The optional companion on the Plex machine for Crucible on iPhone, iPad and Apple TV.
#[derive(Parser)]
#[command(name = "crucible-server", version, about)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Clone, Copy, ValueEnum)]
enum PolicyArgument {
    OnlyMe,
    MyPlexHome,
    Everyone,
}

/// What a first start may be told, each from the environment too since a container has no command line of its own. A server that is
/// set up keeps what its setup wrote.
#[derive(Args)]
struct FirstStart {
    #[arg(long, env = "PLEX_URL")]
    plex_url: Option<String>,
    /// An OpenAI-compatible model server, such as http://192.168.1.20:11434/v1 for Ollama on another computer.
    #[arg(long, env = "CRUCIBLE_MODEL_URL")]
    model_url: Option<String>,
    /// The model's name as its server lists it; the best it finds when left out.
    #[arg(long, env = "CRUCIBLE_MODEL")]
    model: Option<String>,
}

impl FirstStart {
    /// The setup these ask for. A form on a NAS passes a field left empty as an empty value, which says nothing.
    fn setup(self) -> setup::Options {
        let said = |value: Option<String>| value.map(|text| text.trim().to_string()).filter(|text| !text.is_empty());
        setup::Options {
            plex_url: said(self.plex_url),
            model: setup::ModelOptions { url: said(self.model_url), name: said(self.model), pick_first: true, ..Default::default() },
            no_service: true,
            ..Default::default()
        }
    }
}

#[derive(Subcommand)]
enum Command {
    /// Sign in with Plex by pointing Crucible on an iPhone or iPad at a code, start the service and pair that device.
    Setup {
        #[arg(long, env = "PLEX_URL")]
        plex_url: Option<String>,
        /// Read the owner's Plex token from this file instead of signing in at plex.tv/link (a Docker secret).
        #[arg(long)]
        token_file: Option<PathBuf>,
        /// An OpenAI-compatible model server, such as http://127.0.0.1:11434/v1 for Ollama, or a hosted service's
        /// https:// address.
        #[arg(long)]
        model_url: Option<String>,
        /// The model's name as its server lists it. Needed for a hosted service; otherwise setup offers the best it finds.
        #[arg(long)]
        model: Option<String>,
        /// A file holding the key the service at --model-url asks for (a Docker secret). It is kept beside the
        /// config, readable only by this user.
        #[arg(long, env = "CRUCIBLE_MODEL_KEY_FILE")]
        model_key_file: Option<PathBuf>,
        /// The model's context window in tokens, when the service does not state it.
        #[arg(long)]
        model_context: Option<u32>,
        #[arg(long, value_enum)]
        policy: Option<PolicyArgument>,
        /// Take every default without asking, and agree to what a model outside your network is sent when
        /// --model-url names one or one was agreed to before.
        #[arg(long, short)]
        yes: bool,
        /// Do not install a service; run `serve` yourself.
        #[arg(long)]
        no_service: bool,
        /// Ask about every choice (who may use it, ffmpeg, the model, the service) and sign in at plex.tv/link,
        /// instead of taking the defaults and waiting for Crucible on an iPhone or iPad to scan the code.
        #[arg(long)]
        ask: bool,
    },
    /// Run the server (what the service runs).
    Serve {
        /// On a computer that is not set up yet, set up first and then run: the code to scan goes to the log. This is how a
        /// container starts, so a NAS needs no second command.
        #[arg(long)]
        set_up_first: bool,
        #[command(flatten)]
        first: FirstStart,
    },
    /// Show how requested titles download, live on Crucible's request and Discover cards, from your qBittorrent.
    /// Without options, says what it finds; qBittorrent on this computer that skips sign-in for localhost needs nothing.
    Downloads {
        /// qBittorrent's Web UI address, such as http://127.0.0.1:8080 or http://nas.local:8080.
        #[arg(long)]
        url: Option<String>,
        /// The Web UI user, when it asks for a sign-in; the password is asked for, or read from --password-file.
        #[arg(long)]
        username: Option<String>,
        /// A file holding the Web UI password (a Docker secret). It is kept beside the config, readable only by this user.
        #[arg(long)]
        password_file: Option<PathBuf>,
        /// Look for qBittorrent on this computer again instead of at a named address.
        #[arg(long, conflicts_with_all = ["url", "off"])]
        auto: bool,
        /// Stop reading qBittorrent; requests show what Seerr says alone.
        #[arg(long, conflicts_with_all = ["url", "username", "password_file", "on"])]
        off: bool,
        /// Read qBittorrent again after --off.
        #[arg(long)]
        on: bool,
    },
    /// Show a new pairing code for another device.
    Pair,
    /// List paired devices.
    Devices,
    /// Unpair a device by its id.
    Unpair { id: String },
    /// Show the model that writes recaps and answers, or change it without running setup again.
    Model {
        /// An OpenAI-compatible model server on this machine or your tailnet, or a hosted service's https:// address.
        #[arg(long)]
        url: Option<String>,
        /// The model's name as the service lists it.
        #[arg(long)]
        name: Option<String>,
        /// A file holding the key the service asks for. It is kept beside the config, readable only by this user.
        #[arg(long)]
        key_file: Option<PathBuf>,
        /// The model's context window in tokens, when the service does not state it.
        #[arg(long)]
        context: Option<u32>,
        /// Use no model: skips keep working, recaps and answers stop.
        #[arg(long)]
        off: bool,
        /// Agree to what a model outside your network is sent without being asked.
        #[arg(long, short)]
        yes: bool,
    },
    /// Research the files of your Other Videos libraries (sports, adult or anything else) with your model and write
    /// proper titles, dates, descriptions, people and artwork into Plex; take it back with --undo. Without options,
    /// shows every requirement and where it stands.
    #[command(name = "research", alias = "sports")]
    Sports {
        /// Search with the SearXNG at this address, with its JSON format on, such as http://127.0.0.1:8888.
        #[arg(long)]
        searxng: Option<String>,
        /// Search with Brave Search, using the key in this file. It is kept beside the config, readable only by this user.
        #[arg(long)]
        brave_key_file: Option<PathBuf>,
        /// Look adult files up in ThePornDB first, by their fingerprint and name, with the API key in this file (a free
        /// account's, from https://theporndb.net/user/api-tokens). It is kept beside the config, readable only by this user.
        #[arg(long, value_name = "FILE")]
        theporndb_key_file: Option<PathBuf>,
        /// Stop asking ThePornDB and forget its key.
        #[arg(long, conflicts_with = "theporndb_key_file")]
        no_theporndb: bool,
        /// An Other Videos library to research, by name; repeat for more. Replaces the libraries chosen before.
        #[arg(long = "library")]
        libraries: Vec<String>,
        /// Start researching new files.
        #[arg(long)]
        on: bool,
        /// Stop researching; what was written stays.
        #[arg(long, conflicts_with = "on")]
        off: bool,
        /// Agree to where searches go without being asked.
        #[arg(long)]
        agree: bool,
        /// The hours research may run on this machine's clock, such as "mon-fri 01-07, sat-sun all day" or "daily 22-06"
        /// (past midnight into the next day); "always" runs at any time.
        #[arg(long, value_name = "HOURS")]
        schedule: Option<String>,
        /// What a chosen library holds, as LIBRARY=KIND (sports, adult or general); repeat for more.
        #[arg(long = "kind", value_name = "LIBRARY=KIND")]
        kinds: Vec<String>,
        /// Research this file name and print what Plex would show, writing nothing; to judge a model.
        #[arg(long = "try", value_name = "FILE NAME")]
        try_name: Option<String>,
        /// What the file given to --try is: sports (the default), adult or general.
        #[arg(long = "as", value_name = "KIND", requires = "try_name")]
        try_kind: Option<String>,
        /// Take research back from one file, by its file name or rating key: Plex shows it as it was, and it is not
        /// researched again until asked.
        #[arg(long, value_name = "FILE NAME")]
        undo: Option<String>,
        /// Take research back from every file of a library, by its name.
        #[arg(long, value_name = "LIBRARY")]
        undo_library: Option<String>,
        /// Research one file again from scratch, by its file name or rating key, including one taken back.
        #[arg(long, value_name = "FILE NAME")]
        again: Option<String>,
    },
    /// Check Plex, the model, ffmpeg, the certificate and the service.
    Doctor,
    /// Make a new certificate, which unpairs every device.
    RotateCertificate,
    /// Make subtitles for a Plex item in a language, by its rating key: its own subtitles in another language, or its
    /// speech through a Whisper model, translated by your model and written beside the video as a styled .ass file.
    Subtitles {
        rating_key: String,
        /// The language to make, as a two-letter code.
        #[arg(long, default_value = "en")]
        language: String,
        /// Listen to the speech even when the video has subtitles in another language.
        #[arg(long)]
        from_speech: bool,
    },
    /// Look for a film, show or episode by what you remember of it, as search in Crucible does, and print what was found
    /// and where in it the scene begins, to judge a model.
    Find {
        /// What you remember: a scene, the plot, a line, a misspelt title.
        #[arg(required = true, num_args = 1..)]
        words: Vec<String>,
        /// The language of the reasons, as a two-letter code.
        #[arg(long, default_value = "en")]
        language: String,
        /// Print the answer as JSON.
        #[arg(long)]
        json: bool,
    },
    /// Summarise a video file on this machine from its subtitles and print the checked summary, to judge a model.
    Summarize {
        file: PathBuf,
        #[arg(long, default_value = "")]
        show: String,
        #[arg(long, default_value = "")]
        title: String,
        #[arg(long, default_value = "")]
        synopsis: String,
        #[arg(long, default_value = "")]
        characters: String,
        /// Judge the model at this address instead of the one that is set; needs --model.
        #[arg(long)]
        model_url: Option<String>,
        /// The model's name as its server lists it: at --model-url, or another model of the server that is set.
        #[arg(long)]
        model: Option<String>,
        /// A file holding the key the model service asks for; without it, the key kept for that address is used.
        #[arg(long)]
        model_key_file: Option<PathBuf>,
        /// Agree to sending the episode to a model outside your network without being asked.
        #[arg(long, short)]
        yes: bool,
    },
    /// Install or remove the background service.
    Service {
        #[arg(value_enum)]
        action: ServiceAction,
    },
}

#[derive(Clone, Copy, ValueEnum)]
enum ServiceAction {
    Install,
    Uninstall,
}

fn context(paths: &Paths) -> Result<(Config, Store), String> {
    let config = Config::load_set_up(&paths.config())?;
    let store = Store::open(&paths.database()).map_err(|error| error.to_string())?;
    Ok((config, store))
}

/// Whether an earlier setup finished here: it knows the Plex server and is signed in to it.
fn is_set_up(paths: &Paths) -> bool {
    Config::load_set_up(&paths.config()).is_ok_and(|config| !config.machine_identifier.is_empty())
        && std::fs::read_to_string(paths.plex_token()).is_ok_and(|token| !token.trim().is_empty())
}

async fn run(command: Command, paths: Paths) -> Result<(), String> {
    match command {
        Command::Setup { plex_url, token_file, model_url, model, model_key_file, model_context, policy, yes, no_service, ask } => {
            let policy = policy.map(|policy| match policy {
                PolicyArgument::OnlyMe => Policy::OnlyMe,
                PolicyArgument::MyPlexHome => Policy::MyPlexHome,
                PolicyArgument::Everyone => Policy::Everyone,
            });
            let model =
                setup::ModelOptions { url: model_url, name: model, key_file: model_key_file, context: model_context, assume_yes: yes, pick_first: !ask };
            setup::run(&paths, setup::Options { plex_url, token_file, model, policy, assume_yes: yes, no_service, ask }).await
        }
        Command::Model { url, name, key_file, context, off, yes } => {
            setup::model(&paths, setup::ModelOptions { url, name, key_file, context, assume_yes: yes, pick_first: false }, off).await
        }
        Command::Serve { set_up_first, first } => {
            if set_up_first && !is_set_up(&paths) {
                tokio::select! {
                    done = setup::run(&paths, first.setup()) => done?,
                    _ = serve::asked_to_stop() => return Ok(()),
                }
            }
            serve::run(&paths).await
        }
        Command::Downloads { url, username, password_file, auto, off, on } => {
            setup::downloads(&paths, setup::DownloadsOptions { url, username, password_file, auto, off, on }).await
        }
        Command::Sports {
            searxng,
            brave_key_file,
            theporndb_key_file,
            no_theporndb,
            libraries,
            on,
            off,
            agree,
            schedule,
            kinds,
            try_name,
            try_kind,
            undo,
            undo_library,
            again,
        } => {
            let options = sports::cli::Options {
                searxng,
                brave_key_file,
                theporndb_key_file,
                no_theporndb,
                libraries,
                on,
                off,
                agree,
                schedule,
                kinds,
                try_name,
                try_kind,
                undo,
                undo_library,
                again,
            };
            sports::cli::run(&paths, options).await
        }
        Command::Pair => {
            let (config, store) = context(&paths)?;
            let identity = tls::load_or_create(&paths, &config.name).map_err(|error| error.to_string())?;
            setup::show_pairing(&config, &identity.fingerprint, &store)
        }
        Command::Devices => {
            let (_, store) = context(&paths)?;
            let devices = store.devices().map_err(|error| error.to_string())?;
            if devices.is_empty() {
                println!("No devices are paired. Pair one with crucible-server pair.");
            }
            for device in devices {
                println!("{}  {} ({})", device.id, device.name, device.platform);
            }
            Ok(())
        }
        Command::Unpair { id } => {
            let (_, store) = context(&paths)?;
            match store.remove_device(&id).map_err(|error| error.to_string())? {
                true => {
                    println!("Unpaired {id}.");
                    Ok(())
                }
                false => Err(format!("No device {id}. See crucible-server devices.")),
            }
        }
        Command::Doctor => {
            let checks = doctor::run(&paths).await;
            let failed = checks.iter().filter(|check| !check.ok).count();
            for check in &checks {
                println!("{} {:<24} {}", if check.ok { "✓" } else { "✗" }, check.name, check.detail);
            }
            if failed == 0 {
                Ok(())
            } else {
                Err(format!("{failed} check{} failed.", if failed == 1 { "" } else { "s" }))
            }
        }
        Command::RotateCertificate => {
            let (config, store) = context(&paths)?;
            tls::create(&paths, &config.name).map_err(|error| error.to_string())?;
            let removed = store.remove_all_devices().map_err(|error| error.to_string())?;
            println!("New certificate made; {removed} devices unpaired. Restart the service, then pair again.");
            Ok(())
        }
        Command::Summarize { file, show, title, synopsis, characters, model_url, model, model_key_file, yes } => {
            let brain = setup::model_to_judge(&paths, model_url, model, model_key_file.as_deref(), yes).await?;
            let lines = dialogue::local_story(&file).await.map_err(|error| error.to_string())?;
            let label = file.file_stem().map(|stem| stem.to_string_lossy().into_owned()).unwrap_or_default();
            let source = SummarySource { show, label, title, synopsis, roster: characters, lines };
            let started = std::time::Instant::now();
            let (text, grounded) = write_summary(&brain, &source).await.map_err(|error| error.to_string())?;
            println!(
                "{text}\n\n{} · {} dialogue lines · {:.1} s",
                if grounded { "grounded" } else { "not grounded" },
                source.lines.len(),
                started.elapsed().as_secs_f64()
            );
            Ok(())
        }
        Command::Subtitles { rating_key, language, from_speech } => subtitles(&paths, &rating_key, &language, from_speech).await,
        Command::Find { words, language, json } => find(&paths, &words.join(" "), &language, json).await,
        Command::Service { action: ServiceAction::Install } => {
            let at = service::install(&paths.root, &paths.log()).map_err(|error| error.to_string())?;
            println!("Installed {}.", at.display());
            Ok(())
        }
        Command::Service { action: ServiceAction::Uninstall } => service::uninstall().map_err(|error| error.to_string()),
    }
}

/// Looks for a title as the owner, with the configured model, and says what fits and where the scene is in the best one.
async fn find(paths: &Paths, query: &str, language: &str, as_json: bool) -> Result<(), String> {
    let config = Config::load_set_up(&paths.config())?;
    let token = std::fs::read_to_string(paths.plex_token()).map_err(|_| "Crucible Server is not signed in to Plex. Run crucible-server setup.".to_string())?;
    let token = token.trim();
    let model = config.usable_model()?.cloned().ok_or("No model is set. Choose one with crucible-server model.")?;
    if !Finder::may_use(&model) {
        return Err("Searching in your own words reads your library's titles and synopses, so it only works with a model on your own network.".into());
    }
    let client = setup::client_id(paths).map_err(|error| error.to_string())?;
    let plex = Plex::new(&config.plex_url, &client);
    let store = std::sync::Arc::new(Store::open(&paths.database()).map_err(|error| error.to_string())?);
    let transcripts = Transcripts::open(&paths.transcripts()).map_err(|error| error.to_string())?;
    let hidden = config.sports.adult_libraries().collect();
    let writer = Writer { plex: plex.clone(), brain: Brain::with_stored_key(model.clone(), paths), store, config: std::sync::Arc::new(config) };
    let finder = Finder::new(plex.clone(), Brain::with_stored_key(model, paths), std::sync::Arc::new(writer), std::sync::Arc::new(transcripts));
    let started = std::time::Instant::now();
    let found = finder.find(query, token, &hidden, language).await.map_err(|error| error.to_string())?;
    let took = started.elapsed().as_secs_f64();
    let mut names = Vec::new();
    for rating_key in found.matches.iter().map(|title| &title.rating_key).chain(found.similar.iter().map(|title| &title.rating_key)) {
        let item = plex.item(rating_key, token).await.map_err(|error| error.to_string())?;
        names.push(match &item.grandparent_title {
            Some(show) => format!("{show} {} {}", item.label(), item.title),
            None => item.title,
        });
    }
    if as_json {
        println!("{}", serde_json::json!({"query": query, "names": names, "found": found, "took": took}));
        return Ok(());
    }
    for (found, name) in found.matches.iter().zip(&names) {
        println!("{name} ({})\n  {}", format!("{:?}", found.sure).to_lowercase(), found.reason);
        if let Some(moment) = &found.moment {
            println!("  From {}: {}", dialogue::timestamp(moment.start_ms), moment.line);
        }
    }
    for name in &names[found.matches.len()..] {
        println!("Like it: {name}");
    }
    for outside in &found.outside {
        println!("Not in the library: {}{}", outside.title, outside.year.map(|year| format!(" ({year})")).unwrap_or_default());
    }
    if found.matches.is_empty() && found.outside.is_empty() {
        println!("Nothing in the library fits.");
    }
    println!("{took:.1} s");
    Ok(())
}

/// Makes subtitles as the owner, with the configured model, and says what was written.
async fn subtitles(paths: &Paths, rating_key: &str, language: &str, from_speech: bool) -> Result<(), String> {
    let config = std::sync::Arc::new(Config::load(&paths.config()).map_err(|error| format!("{error}. Run crucible-server setup first."))?);
    let token = std::fs::read_to_string(paths.plex_token()).map_err(|_| "Crucible Server is not signed in to Plex. Run crucible-server setup.".to_string())?;
    let model = config.usable_model()?.cloned().ok_or("No model is set. Choose one with crucible-server model.")?;
    let client = setup::client_id(paths).map_err(|error| error.to_string())?;
    let plex = Plex::new(&config.plex_url, &client);
    let subtitler = Subtitler::new(plex, Brain::with_stored_key(model, paths), config.clone());
    let made = subtitler.make(rating_key, language, token.trim(), false, from_speech, &|_| {}).await.map_err(|error| error.to_string())?;
    println!(
        "Wrote {} ({} lines from the video's {}) in {} s{}.",
        made.file,
        made.cues,
        match made.origin {
            Origin::Subtitles => "subtitles",
            Origin::Speech => "speech",
        },
        made.seconds,
        made.stream_id.map(|id| format!("; Plex lists it as stream {id}")).unwrap_or_default()
    );
    Ok(())
}

#[tokio::main]
async fn main() -> ExitCode {
    let cli = Cli::parse();
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_env("CRUCIBLE_SERVER_LOG").unwrap_or_else(|_| "crucible_server=info".into()))
        .with_writer(std::io::stderr)
        .init();
    let paths = match Paths::discover() {
        Ok(paths) => paths,
        Err(error) => {
            eprintln!("{error}");
            return ExitCode::FAILURE;
        }
    };
    if let Err(error) = paths.ensure() {
        eprintln!("Could not create {}: {error}", paths.root.display());
        return ExitCode::FAILURE;
    }
    match run(cli.command, paths).await {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("{message}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn first_start(words: &[&str]) -> setup::Options {
        let cli = Cli::parse_from(["crucible-server", "serve", "--set-up-first"].iter().chain(words));
        match cli.command {
            Command::Serve { set_up_first: true, first } => first.setup(),
            _ => panic!("serve with a first start"),
        }
    }

    #[test]
    fn a_form_s_empty_fields_say_nothing() {
        let options = first_start(&["--plex-url", "", "--model-url", " ", "--model", ""]);
        assert_eq!((options.plex_url, options.model.url, options.model.name), (None, None, None));
    }

    #[test]
    fn a_first_start_sets_up_without_asking_or_installing_a_service() {
        let options = first_start(&["--plex-url", "http://192.168.1.5:32400", "--model-url", "http://192.168.1.20:11434/v1 "]);
        assert_eq!(options.plex_url.as_deref(), Some("http://192.168.1.5:32400"));
        assert_eq!(options.model.url.as_deref(), Some("http://192.168.1.20:11434/v1"));
        assert!(options.no_service && options.model.pick_first && !options.ask);
    }
}
