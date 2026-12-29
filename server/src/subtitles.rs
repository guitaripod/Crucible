//! Subtitles made on demand in the viewer's language. The words come from the file's own subtitles in another
//! language when it has them (exact timing, the studio's own text), otherwise from the speech itself through a
//! Whisper model; the owner's model translates them a scene at a time, and the result is written beside the video as
//! a styled `.ass` file Plex picks up, then chosen for the person who asked.

use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, LazyLock, Mutex, PoisonError};
use std::time::{Duration, Instant};

use futures_util::future::join_all;
use regex::Regex;
use serde::Serialize;
use serde_json::{json, Value};
use tokio::process::Command;

use crate::brain::{Brain, BrainError};
use crate::config::Config;
use crate::dialogue;
use crate::plex::{Item, Plex, PlexError, Stream};
use crate::recap::{iso639_2, language_name};

/// Cues sent to the model at once: a scene or two, enough for it to follow who says what.
const BATCH: usize = 40;
/// Cues one review request checks.
const REVIEW_BATCH: usize = 60;
/// Batches translated at the same time.
const IN_FLIGHT: usize = 4;
/// Cues before and after a batch shown to the model for context only.
const BEFORE: usize = 6;
const AFTER: usize = 3;
/// Tokens a batch's translation may take, beside the model's thinking.
const BATCH_TOKENS: u32 = 6_000;
/// The longest a subtitle line runs, as streaming services set it.
const LINE_CHARS: usize = 42;
/// The shortest time a cue stays up when the next one leaves room.
const SHORTEST_MS: u64 = 1_000;
/// The gap kept before the next cue when a short one is lengthened.
const GAP_MS: u64 = 80;
/// How long Plex is given to list the new file.
const PLEX_WAIT: Duration = Duration::from_secs(90);
/// The longest a line heard in speech stays up: Whisper's segments often run on through the silence after them.
const SPOKEN_BASE_MS: u64 = 1_500;
const SPOKEN_PER_CHAR_MS: u64 = 220;
/// What marks a file as this server's, so it is replaced only when it is ours.
const SIGNATURE: &str = "; Made by Crucible Server";

#[derive(Debug, thiserror::Error)]
pub enum SubtitleError {
    #[error(transparent)]
    Plex(#[from] PlexError),
    #[error(transparent)]
    Brain(#[from] BrainError),
    #[error("Crucible Server does not know the language {0}")]
    Language(String),
    #[error("the video is not on this computer, so its subtitles cannot be written beside it")]
    NotLocal,
    #[error("the video has no subtitles to translate and no Whisper model to listen to it; add one to your model server")]
    NothingToTranslate,
    #[error("ffmpeg could not read the video: {0}")]
    Ffmpeg(String),
    #[error("the Whisper model could not transcribe the video: {0}")]
    Transcriber(String),
    #[error("{0} already exists and was not made by Crucible Server")]
    NotOurs(String),
    #[error("could not write the subtitles: {0}")]
    Write(String),
    #[error("subtitles for this video are already being made")]
    Busy,
    #[error("the model translated too few lines; try again")]
    Incomplete,
}

/// One timed subtitle, as read and as written.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cue {
    pub start_ms: u64,
    pub end_ms: u64,
    /// The words, one entry per line on screen, without speaker labels, readings or markup.
    pub lines: Vec<String>,
    /// Who says each line, when the source names them.
    pub speakers: Vec<Option<String>>,
    /// Shown at the top of the picture, as the source placed it.
    pub top: bool,
    /// Sung rather than spoken.
    pub song: bool,
}

/// Where the words came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Origin {
    Subtitles,
    Speech,
}

/// The share of the lines' work the first translation takes; the review is the rest.
const TRANSLATING_SHARE: f64 = 0.6;

/// What is being done for a request right now. `fraction` is how much of the lines' work, translation and review
/// together, is done; the other stages cannot say how long they take.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "lowercase", tag = "stage")]
pub enum Step {
    Reading,
    Listening,
    Translating { fraction: f64 },
    Checking { fraction: f64 },
    Adding,
}

impl Step {
    fn translating(done: usize, of: usize) -> Self {
        Step::Translating { fraction: TRANSLATING_SHARE * share(done, of) }
    }

    fn checking(done: usize, of: usize) -> Self {
        Step::Checking { fraction: TRANSLATING_SHARE + (1.0 - TRANSLATING_SHARE) * share(done, of) }
    }
}

fn share(done: usize, of: usize) -> f64 {
    done.min(of) as f64 / of.max(1) as f64
}

/// Told each step as a request reaches it.
pub type Report<'a> = &'a (dyn Fn(Step) + Send + Sync);

/// What a request made.
#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Made {
    pub language: String,
    pub origin: Origin,
    pub cues: usize,
    pub file: String,
    pub stream_id: Option<u64>,
    pub seconds: u64,
}

/// A Whisper model behind an OpenAI-compatible `/audio/transcriptions`, such as whisper.cpp's server behind llama-swap.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Transcriber {
    pub url: String,
    pub name: String,
}

pub struct Subtitler {
    pub plex: Plex,
    pub brain: Brain,
    pub config: Arc<Config>,
    http: reqwest::Client,
    making: Mutex<HashSet<String>>,
}

static SPEAKER: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[（(]([^()（）]{1,24}(?:[（(][^()（）]*[)）])?[^()（）]{0,12})[)）]\s*").expect("speaker pattern"));
static READING: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"([\p{Han}々〆ヵヶ]+)[（(][\p{Hiragana}\p{Katakana}ー・]+[)）]").expect("reading pattern"));
static SOUND: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[（(\[［][^)）\]］]*[)）\]］]$").expect("sound pattern"));
static OVERRIDES: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\{[^}]*\}").expect("override pattern"));
static TAGS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"</?[ibuIBU]>|<font[^>]*>|</font>").expect("tag pattern"));
static TIMING: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(\d+):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d+):(\d{2}):(\d{2})[,.](\d{3})").expect("timing pattern"));

/// The cues of an SRT document, cleaned for translation: speaker labels kept apart, readings and markup removed,
/// sound descriptions and bare music notes dropped.
pub fn parse_cues(srt: &str) -> Vec<Cue> {
    let mut cues = Vec::new();
    for block in srt.replace('\r', "").split("\n\n") {
        let mut rows = block.lines().map(str::trim).filter(|row| !row.is_empty()).skip_while(|row| !TIMING.is_match(row));
        let Some(timing) = rows.next().and_then(|row| TIMING.captures(row)) else { continue };
        let number = |index: usize| timing[index].parse::<u64>().unwrap_or(0);
        let start_ms = ((number(1) * 60 + number(2)) * 60 + number(3)) * 1000 + number(4);
        let end_ms = ((number(5) * 60 + number(6)) * 60 + number(7)) * 1000 + number(8);
        let raw: Vec<&str> = rows.collect();
        let top = raw.iter().any(|row| row.contains("\\an8"));
        let mut lines = Vec::new();
        let mut speakers = Vec::new();
        for row in raw {
            let plain = TAGS.replace_all(&OVERRIDES.replace_all(row, ""), "").replace("\\N", " ").trim().to_string();
            let (speaker, words) = match SPEAKER.captures(&plain) {
                Some(found) => (Some(READING.replace_all(&found[1], "$1").trim().to_string()), plain[found[0].len()..].trim().to_string()),
                None => (None, plain.clone()),
            };
            let words = READING.replace_all(&words, "$1").trim().to_string();
            if words.is_empty() {
                if let Some(speaker) = speaker {
                    if !SOUND.is_match(&plain) || lines.is_empty() {
                        speakers.push(Some(speaker));
                        lines.push(String::new());
                    }
                }
                continue;
            }
            if SOUND.is_match(&words) {
                continue;
            }
            lines.push(words);
            speakers.push(speaker);
        }
        let mut merged_lines: Vec<String> = Vec::new();
        let mut merged_speakers: Vec<Option<String>> = Vec::new();
        for (line, speaker) in lines.into_iter().zip(speakers) {
            match merged_lines.last_mut() {
                Some(last) if last.is_empty() => {
                    *last = line;
                    if speaker.is_some() {
                        *merged_speakers.last_mut().expect("speakers follow lines") = speaker;
                    }
                }
                Some(last) if speaker.is_none() => {
                    if !last.is_empty() {
                        last.push(' ');
                    }
                    last.push_str(&line);
                }
                _ => {
                    merged_lines.push(line);
                    merged_speakers.push(speaker);
                }
            }
        }
        let kept: Vec<(String, Option<String>)> = merged_lines.into_iter().zip(merged_speakers).filter(|(line, _)| !line.is_empty()).collect();
        if kept.is_empty() {
            continue;
        }
        let words: String = kept.iter().map(|(line, _)| line.as_str()).collect::<Vec<_>>().join(" ");
        let unsung = words.trim_matches(|c: char| matches!(c, '♪' | '♫' | '~' | '～' | '〜' | ' ' | '　'));
        if unsung.is_empty() {
            continue;
        }
        let song = words.starts_with('♪') || words.starts_with('♫');
        let (lines, speakers) = kept.into_iter().unzip();
        cues.push(Cue { start_ms, end_ms: end_ms.max(start_ms + 1), lines, speakers, top, song });
    }
    cues.sort_by_key(|cue| cue.start_ms);
    cues
}

/// A two-letter language code's ISO 639-2 form, or `None` for a language Crucible Server cannot name.
fn plex_language(language: &str) -> Option<&'static str> {
    let code = iso639_2(language);
    (code != "eng" || language.split(['-', '_']).next() == Some("en")).then_some(code)
}

/// The language of the first audio stream, as Plex names it.
fn audio_language(item: &Item) -> Option<String> {
    item.part()?.streams.iter().find(|stream| stream.stream_type == 2).and_then(|stream| stream.language_code.clone())
}

/// The subtitle to translate: a text track in another language than the one wanted, the audio's language first, and
/// of those the one for the hard of hearing, whose speaker labels tell the model who is talking.
pub fn source_stream(item: &Item, wanted: &str) -> Option<Stream> {
    let audio = audio_language(item);
    let mut candidates: Vec<&Stream> = item
        .part()?
        .streams
        .iter()
        .filter(|stream| stream.is_subtitle() && stream.is_text() && stream.forced != Some(true))
        .filter(|stream| stream.language_code.as_deref().is_some_and(|code| code != wanted))
        .collect();
    let score = |stream: &&Stream| {
        let speaks = audio.is_some() && stream.language_code == audio;
        let labelled = stream.title.as_deref().is_some_and(|title| title.to_uppercase().contains("SDH"));
        (speaks, labelled)
    };
    candidates.sort_by_key(|stream| std::cmp::Reverse(score(stream)));
    candidates.first().map(|stream| (*stream).clone())
}

/// The two-line layout of an English cue: one line when it fits, otherwise two of near equal length broken after
/// punctuation where one is close to the middle; two speakers each get a line led by a dash.
pub fn layout(text: &str, dialogue: bool) -> Vec<String> {
    let rows: Vec<String> = text.split('\n').map(|row| row.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|row| !row.is_empty()).collect();
    if dialogue && rows.len() >= 2 {
        return rows.iter().take(2).map(|row| format!("- {}", row.trim_start_matches(['-', ' ']))).collect();
    }
    let joined = rows.join(" ");
    if joined.chars().count() <= LINE_CHARS {
        return vec![joined];
    }
    if rows.len() == 2 && rows.iter().all(|row| row.chars().count() <= LINE_CHARS) {
        return rows;
    }
    let words: Vec<&str> = joined.split(' ').collect();
    let total = joined.chars().count();
    let mut best: Option<(usize, i64)> = None;
    let mut left = 0usize;
    for split in 1..words.len() {
        left += words[split - 1].chars().count() + usize::from(split > 1);
        let right = total - left - 1;
        let longest = left.max(right) as i64;
        let after_punctuation = words[split - 1].ends_with([',', '.', '!', '?', '…', ';', ':', '—']);
        let cost = longest * 4 - if after_punctuation { 40 } else { 0 } + if left.max(right) > LINE_CHARS { 400 } else { 0 };
        if best.is_none_or(|(_, known)| cost < known) {
            best = Some((split, cost));
        }
    }
    match best {
        Some((split, _)) => vec![words[..split].join(" "), words[split..].join(" ")],
        None => vec![joined],
    }
}

/// Gives each short cue at least a second on screen where the next cue leaves room.
pub fn pace(cues: &mut [Cue]) {
    for index in 0..cues.len() {
        let next = cues.get(index + 1).map(|cue| cue.start_ms);
        let cue = &mut cues[index];
        if cue.end_ms - cue.start_ms < SHORTEST_MS {
            let wanted = cue.start_ms + SHORTEST_MS;
            cue.end_ms = match next {
                Some(next) if next > cue.end_ms + GAP_MS => wanted.min(next - GAP_MS),
                Some(_) => cue.end_ms,
                None => wanted,
            };
        }
    }
}

fn ass_time(ms: u64) -> String {
    let centiseconds = ms / 10;
    format!("{}:{:02}:{:02}.{:02}", centiseconds / 360_000, centiseconds / 6_000 % 60, centiseconds / 100 % 60, centiseconds % 100)
}

fn ass_text(line: &str) -> String {
    line.replace('{', "(").replace('}', ")").replace('\\', "/")
}

/// The finished file: a clean, heavy sans with a soft dark edge and shadow that reads on any picture, lifted from the
/// bottom edge, songs in a warm italic, lines the source put at the top kept there, and a quick fade in and out.
pub fn render_ass(cues: &[Cue], title: &str, origin: &str) -> String {
    let mut text = format!(
        "[Script Info]\n{SIGNATURE} from {origin}\nTitle: {title}\nScriptType: v4.00+\nWrapStyle: 2\nScaledBorderAndShadow: yes\nYCbCr Matrix: TV.709\nPlayResX: 1920\nPlayResY: 1080\n\n\
[V4+ Styles]\n\
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n\
Style: Default,Noto Sans,66,&H00FFFFFF,&H00FFFFFF,&H00161616,&H8C000000,-1,0,0,0,100,100,0.3,0,1,3.6,1.8,2,200,200,64,1\n\
Style: Top,Noto Sans,66,&H00FFFFFF,&H00FFFFFF,&H00161616,&H8C000000,-1,0,0,0,100,100,0.3,0,1,3.6,1.8,8,200,200,56,1\n\
Style: Song,Noto Sans,62,&H00D2F2FF,&H00D2F2FF,&H00161616,&H8C000000,-1,-1,0,0,100,100,0.3,0,1,3.4,1.8,2,200,200,64,1\n\n\
[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
    );
    for cue in cues.iter().filter(|cue| !cue.lines.is_empty()) {
        let style = if cue.song {
            "Song"
        } else if cue.top {
            "Top"
        } else {
            "Default"
        };
        let body = cue.lines.iter().map(|line| ass_text(line)).collect::<Vec<_>>().join("\\N");
        text.push_str(&format!("Dialogue: 0,{},{},{style},,0,0,0,,{{\\fad(90,70)\\blur0.7}}{body}\n", ass_time(cue.start_ms), ass_time(cue.end_ms)));
    }
    text
}

const TRANSLATE_SYSTEM: &str = "You translate subtitles of a TV episode into {language} for a streaming release.\n\
Rules:\n\
- Read the whole batch first and translate meaning and tone, not word by word; keep threats, sarcasm, jokes and each character's voice.\n\
- Every cue appears on screen at its own moment. Translate every cue id you are given, in order, and never move words from one cue into another: \
when one sentence runs across several cues, split the translation the same way so each cue carries its own part.\n\
- \"speakers\" says who talks; never write a speaker's name into the line unless it is spoken. A cue with two speakers gets one line per speaker, \
separated by \\n, in the same order.\n\
- Use the names fans of the show know in {language}, spelled as in the cast list when it has them.\n\
- Screams, grunts and laughs become short interjections (Argh!, Ugh..., Ha ha!).\n\
- Keep it concise enough to read at a glance: at most about 84 characters per cue.\n\
- \"before\" and \"after\" cues are context only; do not translate them.\n\
Reply with JSON only: {\"cues\":[{\"id\":1,\"text\":\"...\"}]}";

const REVIEW_SYSTEM: &str = "You check a {language} subtitle translation of a TV episode against its source, cue by cue, as a senior editor.\n\
Fix a cue only when it is wrong: it misreads the source, gets who is speaking or who is addressed wrong, takes an idiom literally, says the \
opposite, drops something that matters, or uses a name fans would not recognise. Leave style alone when the meaning is right.\n\
Keep a fix as short as the original, keep \\n between two speakers' lines, and never move words between cues.\n\
Reply with JSON only, listing only the cues you changed: {\"fixes\":[{\"id\":3,\"text\":\"...\"}]}";

impl Subtitler {
    pub fn new(plex: Plex, brain: Brain, config: Arc<Config>) -> Self {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(900))
            .connect_timeout(Duration::from_secs(5))
            .no_proxy()
            .build()
            .expect("an HTTP client builds");
        Subtitler { plex, brain: brain.with_calls(IN_FLIGHT), config, http, making: Mutex::new(HashSet::new()) }
    }

    /// Makes subtitles in `language` (a two-letter code such as "en") for one item, writes them beside the video, has
    /// Plex list them and, with `select`, chooses them for the person whose `token` asked.
    pub async fn make(&self, rating_key: &str, language: &str, token: &str, select: bool, from_speech: bool, report: Report<'_>) -> Result<Made, SubtitleError> {
        let started = Instant::now();
        let wanted = plex_language(language).ok_or_else(|| SubtitleError::Language(language.into()))?;
        let short = language.split(['-', '_']).next().unwrap_or("en").to_lowercase();
        let name = language_name(language).or_else(|| (short == "en").then_some("English")).ok_or_else(|| SubtitleError::Language(language.into()))?;
        {
            let mut making = self.making.lock().unwrap_or_else(PoisonError::into_inner);
            if !making.insert(rating_key.to_string()) {
                return Err(SubtitleError::Busy);
            }
        }
        let result = self.make_now(rating_key, wanted, &short, name, token, select, from_speech, started, report).await;
        self.making.lock().unwrap_or_else(PoisonError::into_inner).remove(rating_key);
        result
    }

    #[allow(clippy::too_many_arguments)]
    async fn make_now(
        &self,
        rating_key: &str,
        wanted: &str,
        short: &str,
        name: &str,
        token: &str,
        select: bool,
        from_speech: bool,
        started: Instant,
        report: Report<'_>,
    ) -> Result<Made, SubtitleError> {
        let item = self.plex.item(rating_key, token).await?;
        let part = item.part().ok_or(SubtitleError::NotLocal)?;
        let video = part.file.as_deref().map(|file| self.config.local_path(file)).filter(|path| path.exists()).ok_or(SubtitleError::NotLocal)?;
        let target = sidecar(&video, short);
        if let Ok(existing) = std::fs::read_to_string(&target) {
            if !existing.contains(SIGNATURE) {
                return Err(SubtitleError::NotOurs(target.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default()));
            }
        }
        let source = if from_speech { None } else { source_stream(&item, wanted) };
        let (mut cues, origin, origin_note) = match source {
            Some(stream) => {
                report(Step::Reading);
                let srt = self.stream_srt(&item, &video, &stream, token).await?;
                let note = format!("the {} subtitles", stream.language_code.as_deref().unwrap_or("source"));
                (parse_cues(&srt), Origin::Subtitles, note)
            }
            None => {
                let transcriber = self.transcriber().await.ok_or(SubtitleError::NothingToTranslate)?;
                report(Step::Listening);
                let language = audio_language(&item);
                let cues = self.transcribe(&transcriber, &video, language.as_deref()).await?;
                (cues, Origin::Speech, format!("speech heard by {}", transcriber.name))
            }
        };
        if cues.is_empty() {
            return Err(SubtitleError::NothingToTranslate);
        }
        tracing::info!(rating_key, cues = cues.len(), ?origin, "translating subtitles");
        let context = self.context(&item, token).await;
        self.translate(&mut cues, name, &context, report).await?;
        pace(&mut cues);
        let title = format!("{} {} · {name}", item.grandparent_title.as_deref().unwrap_or(&item.title), item.label());
        let document = render_ass(&cues, &title, &format!("{origin_note}, translated by {}", self.brain.model.name));
        write_atomically(&target, &document)?;
        let file = target.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
        tracing::info!(rating_key, %file, cues = cues.len(), seconds = started.elapsed().as_secs(), "subtitles written");
        report(Step::Adding);
        let stream_id = self.listed(rating_key, wanted, token).await;
        if let (true, Some(id)) = (select, stream_id) {
            if let Err(error) = self.plex.select_subtitle(part.id, id, token).await {
                tracing::warn!(rating_key, %error, "could not choose the new subtitles");
            }
        }
        Ok(Made { language: short.into(), origin, cues: cues.len(), file, stream_id, seconds: started.elapsed().as_secs() })
    }

    /// The source subtitle as SRT: an embedded track read from the file, or an external one fetched from Plex.
    async fn stream_srt(&self, item: &Item, video: &Path, stream: &Stream, token: &str) -> Result<String, SubtitleError> {
        if let Some(key) = stream.key.as_deref().filter(|key| key.starts_with("/library/streams/")) {
            let bytes = self.plex.download(key, token).await?;
            return dialogue::convert(bytes).await.map_err(|error| SubtitleError::Ffmpeg(error.to_string()));
        }
        let index = stream.index.ok_or_else(|| SubtitleError::Ffmpeg(format!("no stream index for {}", item.title)))?;
        dialogue::extract_local(video, index).await.map_err(|error| SubtitleError::Ffmpeg(error.to_string()))
    }

    /// What the model should know about the episode: the show, the episode, its synopsis and the cast.
    async fn context(&self, item: &Item, token: &str) -> String {
        let show = match item.grandparent_rating_key.as_deref() {
            Some(key) => self.plex.item(key, token).await.ok(),
            None => None,
        };
        let roles = show.as_ref().map_or(&item.roles, |show| &show.roles);
        let cast = roles.iter().filter_map(|role| role.role.clone()).map(|role| role.replace(" (voice)", "")).collect::<Vec<_>>().join(", ");
        format!(
            "Show: {}\nEpisode: {} \"{}\"\nSynopsis: {}\nCast: {}",
            item.grandparent_title.as_deref().unwrap_or(&item.title),
            item.label(),
            item.title,
            item.summary.as_deref().unwrap_or(""),
            cast
        )
    }

    /// Translates every cue in place, a batch at a time with a few batches at once; a batch the model answers only
    /// in part is asked again once for what it left out.
    async fn translate(&self, cues: &mut [Cue], language: &str, context: &str, report: Report<'_>) -> Result<(), SubtitleError> {
        let system = TRANSLATE_SYSTEM.replace("{language}", language);
        let ranges: Vec<(usize, usize)> = (0..cues.len()).step_by(BATCH).map(|start| (start, (start + BATCH).min(cues.len()))).collect();
        let snapshot = cues.to_vec();
        report(Step::translating(0, ranges.len()));
        let done = AtomicUsize::new(0);
        let answers = join_all(ranges.iter().map(|&(start, end)| {
            let batch = self.translate_batch(&system, context, &snapshot, start, end);
            async {
                let answer = batch.await;
                report(Step::translating(done.fetch_add(1, Ordering::Relaxed) + 1, ranges.len()));
                answer
            }
        }))
        .await;
        let mut translated: BTreeMap<usize, String> = BTreeMap::new();
        let mut failure = None;
        for answer in answers {
            match answer {
                Ok(found) => translated.extend(found),
                Err(error) => {
                    tracing::warn!(%error, "a batch of subtitles came back unusable");
                    failure.get_or_insert(error);
                }
            }
        }
        let missing: Vec<usize> = (0..cues.len()).filter(|index| !translated.contains_key(index)).collect();
        if !missing.is_empty() {
            tracing::info!(missing = missing.len(), "asking again for untranslated cues");
            let again = join_all(missing.chunks(BATCH / 4).map(|chunk| self.translate_some(&system, context, &snapshot, chunk))).await;
            for answer in again {
                match answer {
                    Ok(found) => translated.extend(found),
                    Err(error) => {
                        failure.get_or_insert(error);
                    }
                }
            }
        }
        let still = cues.len() - translated.len();
        if still * 20 > cues.len() {
            return Err(match (translated.is_empty(), failure) {
                (true, Some(error)) => error,
                _ => SubtitleError::Incomplete,
            });
        }
        self.review(&mut translated, &snapshot, language, context, report).await;
        for (index, cue) in cues.iter_mut().enumerate() {
            let dialogue = cue.speakers.iter().flatten().collect::<HashSet<_>>().len() >= 2 && cue.lines.len() >= 2;
            cue.lines = translated.get(&index).map(|text| layout(text, dialogue)).unwrap_or_default();
        }
        Ok(())
    }

    /// A second read of every translated cue beside its source and speaker, fixing what the first pass got wrong:
    /// who is speaking to whom, idioms taken literally, lines that say the opposite. A batch that fails keeps the
    /// first pass.
    async fn review(&self, translated: &mut BTreeMap<usize, String>, cues: &[Cue], language: &str, context: &str, report: Report<'_>) {
        let system = REVIEW_SYSTEM.replace("{language}", language);
        let indices: Vec<usize> = translated.keys().copied().collect();
        let batches: Vec<&[usize]> = indices.chunks(REVIEW_BATCH).collect();
        let snapshot = translated.clone();
        report(Step::checking(0, batches.len()));
        let done = AtomicUsize::new(0);
        let (done, of) = (&done, batches.len());
        let answers = join_all(batches.iter().map(|batch| {
            let pairs: Vec<Value> = batch
                .iter()
                .enumerate()
                .map(|(position, &index)| {
                    let cue = &cues[index];
                    let speakers: Vec<&str> = cue.speakers.iter().flatten().map(String::as_str).collect();
                    json!({"id": position + 1, "source": cue.lines.join("\n"), "speakers": speakers, "translation": snapshot[&index]})
                })
                .collect();
            let user = format!("{context}\n\ncues: {}", serde_json::to_string(&pairs).unwrap_or_default());
            let system = system.clone();
            async move {
                let answer = self.brain.ask_json_thinking(&system, &user, BATCH_TOKENS).await;
                report(Step::checking(done.fetch_add(1, Ordering::Relaxed) + 1, of));
                answer
            }
        }))
        .await;
        let mut fixed = 0;
        for (batch, answer) in batches.iter().zip(answers) {
            let reply = match answer {
                Ok(reply) => reply,
                Err(error) => {
                    tracing::warn!(%error, "a review batch came back unusable; keeping the first pass");
                    continue;
                }
            };
            for entry in reply["fixes"].as_array().into_iter().flatten() {
                let (Some(id), Some(text)) = (entry["id"].as_u64(), entry["text"].as_str()) else { continue };
                if let (Some(&index), false) = (batch.get((id as usize).wrapping_sub(1)), text.trim().is_empty()) {
                    translated.insert(index, text.trim().to_string());
                    fixed += 1;
                }
            }
        }
        tracing::info!(fixed, "subtitles reviewed");
    }

    async fn translate_batch(&self, system: &str, context: &str, cues: &[Cue], start: usize, end: usize) -> Result<Vec<(usize, String)>, SubtitleError> {
        let indices: Vec<usize> = (start..end).collect();
        self.translate_some(system, context, cues, &indices).await
    }

    async fn translate_some(&self, system: &str, context: &str, cues: &[Cue], indices: &[usize]) -> Result<Vec<(usize, String)>, SubtitleError> {
        let (Some(&first), Some(&last)) = (indices.first(), indices.last()) else { return Ok(Vec::new()) };
        let shown = |index: usize| {
            let cue = &cues[index];
            let speakers: Vec<&str> = cue.speakers.iter().flatten().map(String::as_str).collect();
            let mut entry = json!({"text": cue.lines.join("\n")});
            if !speakers.is_empty() {
                entry["speakers"] = json!(speakers);
            }
            if cue.song {
                entry["sung"] = json!(true);
            }
            entry
        };
        let before: Vec<Value> = (first.saturating_sub(BEFORE)..first).map(shown).collect();
        let after: Vec<Value> = (last + 1..(last + 1 + AFTER).min(cues.len())).map(shown).collect();
        let batch: Vec<Value> = indices
            .iter()
            .enumerate()
            .map(|(position, &index)| {
                let mut entry = shown(index);
                entry["id"] = json!(position + 1);
                entry
            })
            .collect();
        let user = format!(
            "{context}\n\nbefore: {}\n\ncues: {}\n\nafter: {}",
            serde_json::to_string(&before).unwrap_or_default(),
            serde_json::to_string(&batch).unwrap_or_default(),
            serde_json::to_string(&after).unwrap_or_default()
        );
        let reply = self.brain.ask_json_thinking(system, &user, BATCH_TOKENS).await?;
        let mut found = Vec::new();
        for entry in reply["cues"].as_array().into_iter().flatten() {
            let (Some(id), Some(text)) = (entry["id"].as_u64(), entry["text"].as_str()) else { continue };
            let text = text.trim();
            if let (Some(&index), false) = (indices.get((id as usize).wrapping_sub(1)), text.is_empty()) {
                found.push((index, text.to_string()));
            }
        }
        Ok(found)
    }

    /// The Whisper model to listen with: the one the config names, else the first the model server lists whose name
    /// says Whisper.
    async fn transcriber(&self) -> Option<Transcriber> {
        if let Some(named) = &self.config.transcriber {
            return Some(Transcriber { url: named.url.clone(), name: named.name.clone() });
        }
        let models = self.brain.models().await.ok()?;
        let name = models.into_iter().find(|model| model.to_lowercase().contains("whisper"))?;
        Some(Transcriber { url: self.brain.model.url.clone(), name })
    }

    /// The speech of the video as cues, from its first audio track in `language` when known.
    async fn transcribe(&self, transcriber: &Transcriber, video: &Path, language: Option<&str>) -> Result<Vec<Cue>, SubtitleError> {
        let audio = std::env::temp_dir().join(format!("crucible-speech-{}.wav", uuid::Uuid::new_v4()));
        let extracted = Command::new("ffmpeg")
            .args(["-nostdin", "-loglevel", "error", "-y", "-i"])
            .arg(video)
            .args(["-map", "0:a:0", "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le"])
            .arg(&audio)
            .stdin(Stdio::null())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .output()
            .await
            .map_err(|error| SubtitleError::Ffmpeg(error.to_string()))?;
        if !extracted.status.success() {
            let _ = std::fs::remove_file(&audio);
            return Err(SubtitleError::Ffmpeg(String::from_utf8_lossy(&extracted.stderr).trim().to_string()));
        }
        let bytes = tokio::fs::read(&audio).await.map_err(|error| SubtitleError::Ffmpeg(error.to_string()));
        let _ = std::fs::remove_file(&audio);
        let bytes = bytes?;
        let mut form = reqwest::multipart::Form::new()
            .part("file", reqwest::multipart::Part::bytes(bytes).file_name("speech.wav").mime_str("audio/wav").expect("a valid mime type"))
            .text("model", transcriber.name.clone())
            .text("response_format", "verbose_json")
            .text("temperature", "0");
        if let Some(code) = language.and_then(two_letter) {
            form = form.text("language", code);
        }
        let url = format!("{}/audio/transcriptions", transcriber.url.trim_end_matches('/'));
        let response = self.http.post(&url).multipart(form).send().await.map_err(|error| SubtitleError::Transcriber(error.to_string()))?;
        if !response.status().is_success() {
            let status = response.status();
            let body = response.text().await.unwrap_or_default();
            return Err(SubtitleError::Transcriber(format!("{status}: {}", body.chars().take(300).collect::<String>())));
        }
        let reply: Value = response.json().await.map_err(|error| SubtitleError::Transcriber(error.to_string()))?;
        Ok(speech_cues(&reply))
    }

    /// The new subtitle's stream id once Plex lists it, after asking Plex to look at the item's files again.
    async fn listed(&self, rating_key: &str, wanted: &str, token: &str) -> Option<u64> {
        let ours = |item: &Item| {
            item.part()?
                .streams
                .iter()
                .filter(|stream| stream.is_subtitle() && stream.codec.as_deref() == Some("ass") && stream.language_code.as_deref() == Some(wanted))
                .filter(|stream| stream.key.is_some())
                .map(|stream| stream.id)
                .max()
        };
        if let Err(error) = self.plex.refresh_item(rating_key, token).await {
            tracing::warn!(rating_key, %error, "Plex would not look at the item again");
        }
        let deadline = Instant::now() + PLEX_WAIT;
        while Instant::now() < deadline {
            tokio::time::sleep(Duration::from_secs(2)).await;
            if let Some(id) = self.plex.item(rating_key, token).await.ok().as_ref().and_then(ours) {
                return Some(id);
            }
        }
        None
    }
}

fn two_letter(code: &str) -> Option<&'static str> {
    Some(match code {
        "jpn" | "ja" => "ja",
        "eng" | "en" => "en",
        "kor" | "ko" => "ko",
        "chi" | "zho" | "zh" => "zh",
        "spa" | "es" => "es",
        "fre" | "fra" | "fr" => "fr",
        "ger" | "deu" | "de" => "de",
        "ita" | "it" => "it",
        "por" | "pt" => "pt",
        "rus" | "ru" => "ru",
        "fin" | "fi" => "fi",
        "swe" | "sv" => "sv",
        _ => return None,
    })
}

/// Whisper's segments as cues, without empty ones and the repeated lines a model hallucinates over music.
pub fn speech_cues(reply: &Value) -> Vec<Cue> {
    let mut cues: Vec<Cue> = Vec::new();
    for segment in reply["segments"].as_array().into_iter().flatten() {
        let (Some(start), Some(end), Some(text)) = (segment["start"].as_f64(), segment["end"].as_f64(), segment["text"].as_str()) else { continue };
        let text = text.trim();
        if text.is_empty() || cues.last().is_some_and(|last| last.lines.first().map(String::as_str) == Some(text)) {
            continue;
        }
        let start_ms = (start * 1000.0).max(0.0) as u64;
        let spoken = SPOKEN_BASE_MS + SPOKEN_PER_CHAR_MS * text.chars().count() as u64;
        let end_ms = ((end * 1000.0) as u64).clamp(start_ms + 1, start_ms + spoken);
        cues.push(Cue { start_ms, end_ms, lines: vec![text.to_string()], speakers: vec![None], top: false, song: false });
    }
    cues
}

/// Where the subtitles go: beside the video, named as Plex reads a sidecar, `Episode.en.ass`.
pub fn sidecar(video: &Path, language: &str) -> PathBuf {
    let stem = video.file_stem().map(|stem| stem.to_string_lossy().into_owned()).unwrap_or_default();
    video.with_file_name(format!("{stem}.{language}.ass"))
}

fn write_atomically(target: &Path, document: &str) -> Result<(), SubtitleError> {
    let temporary = target.with_extension("ass.part");
    std::fs::write(&temporary, document).map_err(|error| SubtitleError::Write(error.to_string()))?;
    std::fs::rename(&temporary, target).map_err(|error| {
        let _ = std::fs::remove_file(&temporary);
        SubtitleError::Write(error.to_string())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SDH: &str = "1\n00:00:15,433 --> 00:00:18,978\n♪~\n\n2\n00:01:51,946 --> 00:01:53,905\n(フリーザ)クッフフフ...\n\n\
3\n00:02:06,001 --> 00:02:09,838\nその悪い癖が\nあなた自身の弱点です\n\n4\n00:02:09,839 --> 00:02:12,883\n{\\an8}(悟空)うわあーっ!\n\n\
5\n00:03:58,280 --> 00:04:00,406\n(ベジータ)カカロットに\n仙豆(せんず)を食わせてやれ\n\n6\n00:04:08,707 --> 00:04:10,000\n(爆発音)\n\n\
7\n00:04:20,511 --> 00:04:22,679\n(孫悟飯(ごはん))父さん\n(天津飯(てんしんはん))大丈夫か?\n\n\
8\n00:06:46,156 --> 00:06:48,366\n(ベジータ)\n貴様は知らなかったろうが\n\n9\n00:06:51,787 --> 00:06:55,998\n{\\an8}伝説の超(スーパー)サイヤ人を\n超える存在にな\n";

    #[test]
    fn sdh_cues_keep_speakers_apart_and_drop_sounds_readings_and_bare_music() {
        let cues = parse_cues(SDH);
        assert_eq!(cues.len(), 7);
        assert_eq!(cues[0].lines, vec!["クッフフフ..."]);
        assert_eq!(cues[0].speakers, vec![Some("フリーザ".to_string())]);
        assert_eq!(cues[1].lines, vec!["その悪い癖が あなた自身の弱点です"]);
        assert!(cues[2].top);
        assert_eq!(cues[3].lines, vec!["カカロットに 仙豆を食わせてやれ"]);
        assert_eq!(cues[4].lines, vec!["父さん", "大丈夫か?"]);
        assert_eq!(cues[4].speakers, vec![Some("孫悟飯".to_string()), Some("天津飯".to_string())]);
        assert_eq!(cues[5].lines, vec!["貴様は知らなかったろうが"]);
        assert_eq!(cues[5].speakers, vec![Some("ベジータ".to_string())]);
        assert_eq!(cues[6].lines, vec!["伝説の超サイヤ人を 超える存在にな"]);
        assert!(cues[6].top);
    }

    #[test]
    fn layout_keeps_short_lines_whole_and_balances_long_ones() {
        assert_eq!(layout("Hmph. In exchange,", false), vec!["Hmph. In exchange,"]);
        let two = layout("To possess such power, and yet be felled by a mere laser gun.", false);
        assert_eq!(two, vec!["To possess such power,", "and yet be felled by a mere laser gun."]);
        assert!(two.iter().all(|line| line.chars().count() <= LINE_CHARS));
        assert_eq!(layout("Dad!\nYou okay?", true), vec!["- Dad!", "- You okay?"]);
    }

    #[test]
    fn a_short_cue_gets_a_second_where_the_next_leaves_room() {
        let cue = |start, end| Cue { start_ms: start, end_ms: end, lines: vec!["x".into()], speakers: vec![None], top: false, song: false };
        let mut cues = vec![cue(0, 300), cue(5_000, 5_400), cue(5_600, 6_000)];
        pace(&mut cues);
        assert_eq!(cues[0].end_ms, 1_000);
        assert_eq!(cues[1].end_ms, 5_520);
        assert_eq!(cues[2].end_ms, 6_600);
    }

    #[test]
    fn the_file_is_styled_signed_and_times_in_centiseconds() {
        let cues = vec![Cue {
            start_ms: 3_725_120,
            end_ms: 3_727_000,
            lines: vec!["Hello {there}".into(), "line two".into()],
            speakers: vec![None],
            top: true,
            song: false,
        }];
        let document = render_ass(&cues, "Show S1 · E1 · English", "the jpn subtitles");
        assert!(document.contains(SIGNATURE));
        assert!(document.contains("Dialogue: 0,1:02:05.12,1:02:07.00,Top,,0,0,0,,{\\fad(90,70)\\blur0.7}Hello (there)\\Nline two"));
    }

    #[test]
    fn steps_run_through_one_fraction_from_the_first_line_to_the_last_check() {
        assert_eq!(json!(Step::Listening), json!({"stage": "listening"}));
        assert_eq!(json!(Step::translating(1, 2)), json!({"stage": "translating", "fraction": 0.3}));
        assert_eq!(Step::translating(2, 2), Step::Translating { fraction: TRANSLATING_SHARE });
        assert_eq!(Step::checking(0, 3), Step::Checking { fraction: TRANSLATING_SHARE });
        assert_eq!(Step::checking(3, 3), Step::Checking { fraction: 1.0 });
    }

    #[test]
    fn the_sidecar_sits_beside_the_video_named_for_plex() {
        assert_eq!(sidecar(Path::new("/tv/Show/Show S01E11.mkv"), "en"), PathBuf::from("/tv/Show/Show S01E11.en.ass"));
    }

    #[test]
    fn whisper_segments_become_cues_without_repeats() {
        let reply = json!({"segments": [
            {"start": 1.0, "end": 2.5, "text": " こんにちは"},
            {"start": 2.5, "end": 4.0, "text": " こんにちは"},
            {"start": 4.0, "end": 4.0, "text": " "},
            {"start": 5.0, "end": 6.0, "text": "行くぞ"}
        ]});
        let cues = speech_cues(&reply);
        assert_eq!(cues.iter().map(|cue| cue.lines[0].as_str()).collect::<Vec<_>>(), vec!["こんにちは", "行くぞ"]);
        assert_eq!((cues[0].start_ms, cues[0].end_ms), (1_000, 2_500));
        let long = speech_cues(&json!({"segments": [{"start": 29.25, "end": 52.35, "text": "サイ"}]}));
        assert_eq!(long[0].end_ms, 29_250 + 1_500 + 440);
    }
}
