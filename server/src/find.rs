//! Finding a title from what someone remembers of it: a scene, a plot, a line, a face, a misspelt name. The model
//! reads their words beside the titles of the library, the synopses that fit are put in front of it, and it picks the
//! ones that match. Only titles Plex shows the person asking are ever considered or named.

use std::collections::{BTreeSet, HashMap, HashSet, VecDeque};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde::Serialize;
use serde_json::Value;

use crate::brain::{Brain, BrainError};
use crate::config::Model;
use crate::dialogue::{self, Line};
use crate::net::{model_place, ModelPlace};
use crate::plex::{Item, Plex};
use crate::recap::{language_name, WriteError, Writer};
use crate::store::hash_token;
use crate::transcripts::Transcripts;
use crate::words::{self, Ranking};

/// Titles in a row whose dialogue could not be kept before a pass gives up.
const MOST_FAILURES: usize = 5;
/// Characters of a search that are read.
pub const MOST_CHARS: usize = 300;
/// How long a person's titles are kept before Plex is asked for them again.
const TITLES_FOR: Duration = Duration::from_secs(600);
/// People whose titles are kept at once; the one who searched longest ago goes first.
const MOST_PEOPLE: usize = 8;
/// How long an answer stands for the same words from the same person.
const ANSWERS_FOR: Duration = Duration::from_secs(600);
/// Answers kept at once, oldest out first.
const MOST_ANSWERS: usize = 256;
/// Library titles the model may name in its first reading.
const MOST_TITLES: usize = 6;
/// Titles from anywhere in the library whose synopses share words with the search, put before the model whatever it
/// made of the search.
const MOST_BY_WORDS: usize = 40;
/// Matches an answer holds.
const MOST_MATCHES: usize = 6;
/// Titles like the ones that match an answer holds.
const MOST_SIMILAR: usize = 12;
/// People of a film or show that a search may name.
const MOST_CAST: usize = 6;
/// Characters of a reason that are shown.
const REASON_CHARS: usize = 240;
/// Characters of one synopsis put before the model.
const SYNOPSIS_CHARS: usize = 420;
/// Characters of synopses put before the model at most, however large its window: past this it only gets slower.
const MOST_SYNOPSES: usize = 160_000;
/// Tokens the first reading and the pick may take.
const READ_TOKENS: u32 = 500;
const PICK_TOKENS: u32 = 900;
/// Tokens the search for a moment may take.
const MOMENT_TOKENS: u32 = 120;
/// How long reading the best match's dialogue may hold up an answer before it goes without its moment.
const DIALOGUE_WITHIN: Duration = Duration::from_secs(8);
/// How often the library is looked over for dialogue not read yet.
const READ_EVERY: Duration = Duration::from_secs(3600);
/// How long a model that was not sure at once may weigh the candidates before its first answer stands.
const WEIGH_WITHIN: Duration = Duration::from_secs(25);
/// Titles whose dialogue is looked through for a passage, the ones that say the search's rarest words.
const MOST_HEARD: usize = 150;
/// Titles put before the model for what is said in them.
const MOST_SAID: usize = 12;
/// Subtitle lines that make one passage, and the characters of it the model is shown.
const PASSAGE_LINES: usize = 4;
const PASSAGE_CHARS: usize = 260;
/// How far before the line a moment rests on playback starts.
const LEAD_IN_MS: u64 = 6_000;

const READ_SYSTEM: &str = "You work out which film, show or episode someone is looking for in their own video library. They type what they remember: a scene, \
the plot, a quote, an actor, a character, or a misspelt title, in any language. You get their words and the numbered titles in their library. \
Reply with JSON only: {\"titles\":[numbers from the list they could mean, likeliest first, at most 6],\"words\":[up to 14 single English words the synopsis of \
the right film or episode would contain, spelling corrected, names and close synonyms included],\"outside\":[{\"title\":\"...\",\"year\":1999,\"kind\":\"movie\"}]}. \
Put a title in \"outside\" only when you are sure they mean a film (\"movie\") or show (\"show\") that is not in the list, at most 2; else leave it empty.";

const PICK_SYSTEM: &str = "You find what someone is looking for in their own video library. You get their words and numbered candidates with synopses. \
Pick the candidates they mean, likeliest first, at most 6, and only ones that truly fit what they describe. When they describe a scene, pick the episode it happens \
in, not the show. Trust what you are given over your memory: when a synopsis states what they describe, or lines said in it are the ones they \
quote, that is the one. When nothing you are given states it, you may use what you \
know of the episode or film, but then \"sure\" is \"likely\" at most. For each give \"sure\": \"yes\" when it is certainly the one, \"likely\", or \"maybe\"; and \"reason\": one short \
sentence saying what happens in it that matches their words, revealing nothing else of the story, never guessing and never mentioning the synopsis or the search; \
leave it empty when you cannot say. In \"similar\" give up to 12 other candidates someone after this would also enjoy, closest first: the same kind of story, \
theme, occasion or joke, not merely the same show. Reply with JSON only: \
{\"matches\":[{\"number\":12,\"sure\":\"yes\",\"reason\":\"...\"}],\"similar\":[numbers]}. When none fits, leave both empty.";

const MOMENT_SYSTEM: &str = "You find a moment in an episode or film from its dialogue. You get what someone remembers and the dialogue with timestamps. \
When they describe one scene or line, give the timestamp of the dialogue line where that scene begins, or the line nearest before it happens. When they describe the whole \
story, a character or a mood rather than one moment, or the dialogue does not show where it is, there is no moment. Reply with JSON only: \
{\"at\":\"12:34\"} or {\"at\":null}.";

/// How sure the server is of a match.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Sure {
    Yes,
    Likely,
    Maybe,
}

impl Sure {
    fn parse(value: &Value) -> Sure {
        match value.as_str().map(str::trim) {
            Some("yes") => Sure::Yes,
            Some("likely") => Sure::Likely,
            _ => Sure::Maybe,
        }
    }
}

/// A title of the library that fits the search, and why.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Match {
    pub rating_key: String,
    pub kind: String,
    pub sure: Sure,
    pub reason: String,
    /// Where in it what they describe happens, for the best match when that is one moment its dialogue shows.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub moment: Option<Moment>,
}

/// A title like the ones that match.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Similar {
    pub rating_key: String,
    pub kind: String,
}

/// A film or show the search means that the library does not have.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct Outside {
    pub title: String,
    pub year: Option<i64>,
    pub kind: String,
}

/// What a search found.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct Found {
    pub matches: Vec<Match>,
    pub similar: Vec<Similar>,
    pub outside: Vec<Outside>,
}

/// Where in a video the thing someone remembers happens.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Moment {
    /// Where to start playing, a little before the scene.
    pub start_ms: u64,
    /// The line it rests on.
    pub line: String,
}

/// One film, show or episode a person may see, with what a search can match.
#[derive(Clone, Debug, Default)]
struct Title {
    rating_key: String,
    kind: String,
    name: String,
    show_key: Option<String>,
    synopsis: String,
    added: i64,
    updated: i64,
}

impl Title {
    fn from(item: Item) -> Title {
        let name = match (item.kind.as_str(), &item.grandparent_title) {
            ("episode", Some(show)) => format!("{show} S{}E{} \"{}\"", item.parent_index.unwrap_or(0), item.index.unwrap_or(0), item.title),
            _ => match item.year {
                Some(year) => format!("{} ({year})", item.title),
                None => item.title.clone(),
            },
        };
        let cast: Vec<String> = item
            .roles
            .iter()
            .filter(|_| item.kind != "episode")
            .take(MOST_CAST)
            .map(|person| match person.role.as_deref().filter(|role| !role.is_empty()) {
                Some(role) => format!("{} as {role}", person.tag),
                None => person.tag.clone(),
            })
            .collect();
        let mut synopsis: String = item.summary.unwrap_or_default().split_whitespace().collect::<Vec<_>>().join(" ").chars().take(SYNOPSIS_CHARS).collect();
        if !cast.is_empty() {
            synopsis.push_str(&format!(" With {}.", cast.join(", ")));
        }
        Title {
            rating_key: item.rating_key,
            kind: item.kind,
            name,
            show_key: item.grandparent_rating_key,
            synopsis,
            added: item.added_at.unwrap_or(0),
            updated: item.updated_at.unwrap_or(0),
        }
    }

    fn is_episode(&self) -> bool {
        self.kind == "episode"
    }
}

/// Everything one person may see, ready to be searched.
struct Titles {
    all: Vec<Title>,
    ranking: Ranking,
    read_at: Instant,
}

impl Titles {
    fn new(all: Vec<Title>) -> Titles {
        let ranking = Ranking::of(all.iter().map(|title| format!("{} {}", title.name, title.synopsis)));
        Titles { all, ranking, read_at: Instant::now() }
    }

    /// The films and shows, by their place in `all`, the ones sharing words with the search first, as many as fit.
    fn heads(&self, scores: &HashMap<usize, f64>, room: usize) -> Vec<usize> {
        let mut heads: Vec<usize> = (0..self.all.len()).filter(|index| !self.all[*index].is_episode()).collect();
        heads.sort_by(|a, b| score(scores, *b).total_cmp(&score(scores, *a)));
        fitting(heads, room, |index| self.all[index].name.len() + 8)
    }

    /// What the model picks from: the titles it named and the episodes of the shows among them, those in which words of
    /// the search are said, and whatever else in the library shares the most words with it. Every title it named is given an equal share of the room, so
    /// a long show never crowds out a short one, and within a show the episodes that share words come first.
    fn candidates(&self, named: &[usize], said: &[(usize, String)], scores: &HashMap<usize, f64>, room: usize) -> Vec<usize> {
        let mut by_words: Vec<usize> = scores.keys().copied().collect();
        by_words.sort_by(|a, b| score(scores, *b).total_cmp(&score(scores, *a)).then(a.cmp(b)));
        by_words.truncate(MOST_BY_WORDS);
        let weight = |index: usize| self.all[index].name.len() + self.all[index].synopsis.len() + 10;
        let heard = said.iter().map(|(index, _)| *index);
        let mut chosen = fitting(named.iter().copied().chain(heard).chain(by_words).collect(), room / 3, weight);
        let left = room.saturating_sub(chosen.iter().map(|index| weight(*index)).sum());
        let shows: Vec<&Title> = named.iter().map(|index| &self.all[*index]).filter(|title| title.kind == "show").collect();
        for show in &shows {
            let mut episodes: Vec<usize> = (0..self.all.len()).filter(|index| self.all[*index].show_key.as_deref() == Some(show.rating_key.as_str())).collect();
            episodes.sort_by(|a, b| score(scores, *b).total_cmp(&score(scores, *a)).then(a.cmp(b)));
            let mut kept = fitting(episodes, left / shows.len(), weight);
            kept.sort_unstable();
            chosen.extend(kept);
        }
        let mut seen = HashSet::new();
        chosen.retain(|index| seen.insert(*index));
        chosen
    }
}

fn score(scores: &HashMap<usize, f64>, index: usize) -> f64 {
    scores.get(&index).copied().unwrap_or(0.0)
}

/// The first of `indices` whose weights together fit `room`.
fn fitting(indices: Vec<usize>, room: usize, weight: impl Fn(usize) -> usize) -> Vec<usize> {
    let mut left = room;
    indices
        .into_iter()
        .take_while(|index| match left.checked_sub(weight(*index)) {
            Some(rest) => {
                left = rest;
                true
            }
            None => false,
        })
        .collect()
}

/// The entries `numbers` (counted from 1) name in `offered`, each once, in the model's order.
fn named_in(numbers: &Value, offered: &[usize]) -> Vec<usize> {
    let mut seen = HashSet::new();
    numbers
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|number| number.as_u64().or_else(|| number.as_str()?.trim().parse().ok()))
        .filter_map(|number| offered.get((number as usize).checked_sub(1)?).copied())
        .filter(|index| seen.insert(*index))
        .collect()
}

/// The titles the model says the library lacks, without any it has after all.
fn outside_in(value: &Value, titles: &[Title]) -> Vec<Outside> {
    let have: HashSet<String> = titles
        .iter()
        .filter(|title| !title.is_episode())
        .map(|title| words::plain(title.name.rsplit_once(" (").map_or(&title.name, |(name, _)| name)))
        .collect();
    value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            let title = entry["title"].as_str()?.trim();
            let kind = if entry["kind"].as_str() == Some("show") { "show" } else { "movie" };
            let year = entry["year"].as_i64().filter(|year| (1870..2200).contains(year));
            (!title.is_empty() && title.chars().count() <= 200 && !have.contains(&words::plain(title))).then(|| Outside {
                title: title.into(),
                year,
                kind: kind.into(),
            })
        })
        .take(2)
        .collect()
}

/// The candidates the model picked, each once, in its order.
fn matches_in(picked: &Value, candidates: &[usize], titles: &[Title]) -> Vec<Match> {
    let mut seen = HashSet::new();
    picked["matches"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            let index = *named_in(&Value::Array(vec![entry["number"].clone()]), candidates).first()?;
            let title = &titles[index];
            seen.insert(index).then(|| Match {
                rating_key: title.rating_key.clone(),
                kind: title.kind.clone(),
                sure: Sure::parse(&entry["sure"]),
                reason: entry["reason"].as_str().unwrap_or_default().trim().chars().take(REASON_CHARS).collect(),
                moment: None,
            })
        })
        .take(MOST_MATCHES)
        .collect()
}

/// The candidates the model calls similar, without the ones that match.
fn similar_in(picked: &Value, candidates: &[usize], titles: &[Title], matches: &[Match]) -> Vec<Similar> {
    named_in(&picked["similar"], candidates)
        .into_iter()
        .map(|index| &titles[index])
        .filter(|title| matches.iter().all(|found| found.rating_key != title.rating_key))
        .take(MOST_SIMILAR)
        .map(|title| Similar { rating_key: title.rating_key.clone(), kind: title.kind.clone() })
        .collect()
}

/// Where the model says the moment is, as a real line of the dialogue: the last one at or before the time it gave.
fn moment_at(reply: &Value, lines: &[Line]) -> Option<Moment> {
    let at = crate::brain::parse_timestamp(reply["at"].as_str()?)?;
    let last = lines.last()?.start_ms;
    let line = lines.iter().rev().find(|line| line.start_ms / 1000 * 1000 <= at).filter(|_| at <= last + 60_000)?;
    Some(Moment { start_ms: line.start_ms.saturating_sub(LEAD_IN_MS), line: line.text.clone() })
}

/// Answers given lately, so going back to a search or typing it again on another device asks the model nothing.
struct Kept<T> {
    answers: Mutex<VecDeque<(String, Instant, T)>>,
}

impl<T: Clone> Kept<T> {
    fn new() -> Self {
        Kept { answers: Mutex::new(VecDeque::new()) }
    }

    fn get(&self, key: &str) -> Option<T> {
        let answers = self.answers.lock().unwrap_or_else(PoisonError::into_inner);
        answers.iter().find(|(kept, at, _)| kept == key && at.elapsed() < ANSWERS_FOR).map(|(_, _, answer)| answer.clone())
    }

    fn keep(&self, key: String, answer: T) {
        let mut answers = self.answers.lock().unwrap_or_else(PoisonError::into_inner);
        answers.retain(|(kept, at, _)| *kept != key && at.elapsed() < ANSWERS_FOR);
        while answers.len() >= MOST_ANSWERS {
            answers.pop_front();
        }
        answers.push_back((key, Instant::now(), answer));
    }
}

pub struct Finder {
    plex: Plex,
    brain: Brain,
    writer: Arc<Writer>,
    transcripts: Arc<Transcripts>,
    titles: Mutex<HashMap<String, Arc<Titles>>>,
    reading: tokio::sync::Mutex<()>,
    found: Kept<Found>,
}

impl Finder {
    /// Whether searches may go to this model: every one puts the library's titles and synopses before it, more than an
    /// owner agreed to send to a hosted service or would want to pay it for, so only a model on their own network does.
    pub fn may_use(model: &Model) -> bool {
        matches!(model_place(&model.url), ModelPlace::Own)
    }

    pub fn new(plex: Plex, brain: Brain, writer: Arc<Writer>, transcripts: Arc<Transcripts>) -> Self {
        Finder {
            plex,
            brain: brain.with_calls(4),
            writer,
            transcripts,
            titles: Mutex::new(HashMap::new()),
            reading: tokio::sync::Mutex::new(()),
            found: Kept::new(),
        }
    }

    /// Reads the dialogue of everything in the owner's library that is quick to read and was not read before, newest
    /// first, resting after each as long as it took so whatever else uses the drives hardly notices; and again every
    /// hour, for what is new. `hidden` are the libraries left alone.
    pub async fn keep_reading(self: Arc<Self>, owner: String, hidden: impl Fn() -> BTreeSet<String> + Send + 'static) {
        loop {
            match self.read_dialogue(&owner, &hidden()).await {
                Ok(0) => {}
                Ok(count) => tracing::info!(count, "read dialogue for search"),
                Err(error) => tracing::warn!(%error, "could not read dialogue for search"),
            }
            tokio::time::sleep(READ_EVERY).await;
        }
    }

    /// One pass over the library; how many titles' dialogue it read. A title that cannot be kept, as when another process
    /// holds the file, waits for the next pass; several in a row end this one.
    pub async fn read_dialogue(&self, owner: &str, hidden: &BTreeSet<String>) -> Result<usize, WriteError> {
        let titles = self.titles(owner, hidden).await?;
        let library: HashSet<String> = titles.all.iter().filter(|title| title.kind != "show").map(|title| title.rating_key.clone()).collect();
        if library.is_empty() {
            return Ok(0);
        }
        self.transcripts.tidy(&library)?;
        let looked_at = self.transcripts.looked_at()?;
        let mut unread: Vec<&Title> =
            titles.all.iter().filter(|title| title.kind != "show" && looked_at.get(&title.rating_key) != Some(&title.updated)).collect();
        unread.sort_by_key(|title| std::cmp::Reverse(title.added));
        let mut count = 0;
        let mut failures = 0;
        for title in unread {
            if !self.transcripts.has_room()? {
                break;
            }
            let Ok(item) = self.plex.item(&title.rating_key, owner).await else { continue };
            if self.writer.is_out_of_reach(&item) {
                continue;
            }
            let started = Instant::now();
            let lines = self.writer.quick_dialogue(&item, owner).await.unwrap_or_default();
            match self.transcripts.keep(&title.rating_key, title.updated, &lines) {
                Ok(()) => {
                    failures = 0;
                    count += usize::from(!lines.is_empty());
                }
                Err(error) if failures + 1 == MOST_FAILURES => return Err(error.into()),
                Err(error) => {
                    failures += 1;
                    tracing::warn!(%error, "could not keep the dialogue of a title");
                }
            }
            tokio::time::sleep(started.elapsed()).await;
        }
        Ok(count)
    }

    /// Titles in which several of the search's words are said close together, best first, with those lines.
    fn said(&self, query: &str, titles: &Titles) -> Vec<(usize, String)> {
        let wanted = words::telling(query);
        let heard = self.transcripts.saying(query, MOST_HEARD).unwrap_or_else(|error| {
            tracing::warn!(%error, "could not search the dialogue");
            Vec::new()
        });
        let heard: Vec<(usize, Vec<Line>)> =
            heard.into_iter().filter_map(|(key, lines)| Some((titles.all.iter().position(|title| title.rating_key == key)?, lines))).collect();
        let passages: Vec<(usize, String)> = heard
            .iter()
            .flat_map(|(index, lines)| {
                (0..lines.len()).map(|first| {
                    let passage = lines[first..lines.len().min(first + PASSAGE_LINES)].iter().map(|line| line.text.as_str()).collect::<Vec<_>>().join(" ");
                    (*index, passage)
                })
            })
            .collect();
        let ranking = Ranking::of(passages.iter().map(|(_, passage)| passage.clone()));
        let mut ranked: Vec<(usize, f64)> = ranking.scores(query).into_iter().collect();
        ranked.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
        let mut seen = HashSet::new();
        ranked
            .into_iter()
            .map(|(place, _)| &passages[place])
            .filter(|(index, passage)| words::shared(&wanted, passage) >= wanted.len().min(2) && seen.insert(*index))
            .take(MOST_SAID)
            .map(|(index, passage)| (*index, passage.chars().take(PASSAGE_CHARS).collect()))
            .collect()
    }

    /// The model's answer to one question, asked again with time to think when it did not answer in JSON.
    async fn ask(&self, system: &str, user: &str, tokens: u32) -> Result<Value, BrainError> {
        match self.brain.ask_json(system, user, tokens).await {
            Err(BrainError::Shape) => self.brain.ask_json_thinking(system, user, tokens).await,
            answer => answer,
        }
    }

    fn kept_titles(&self, person: &str) -> Option<Arc<Titles>> {
        let titles = self.titles.lock().unwrap_or_else(PoisonError::into_inner);
        titles.get(person).filter(|titles| titles.read_at.elapsed() < TITLES_FOR).cloned()
    }

    /// Everything Plex shows the person behind `token` outside the `hidden` libraries, read again when it is ten
    /// minutes old. Two searches at once read it once.
    async fn titles(&self, token: &str, hidden: &BTreeSet<String>) -> Result<Arc<Titles>, WriteError> {
        let person = format!("{} {}", hash_token(token), hidden.iter().cloned().collect::<Vec<_>>().join(","));
        if let Some(kept) = self.kept_titles(&person) {
            return Ok(kept);
        }
        let _reading = self.reading.lock().await;
        if let Some(kept) = self.kept_titles(&person) {
            return Ok(kept);
        }
        let mut all = Vec::new();
        for section in self.plex.sections(token).await?.into_iter().filter(|section| !hidden.contains(&section.key)) {
            let kinds: &[u8] = match section.kind.as_str() {
                "movie" => &[1],
                "show" => &[2, 4],
                _ => &[],
            };
            for kind in kinds {
                all.extend(self.plex.section_titles(&section.key, *kind, token).await?.into_iter().map(Title::from));
            }
        }
        let read = Arc::new(Titles::new(all));
        let mut titles = self.titles.lock().unwrap_or_else(PoisonError::into_inner);
        titles.retain(|_, titles| titles.read_at.elapsed() < TITLES_FOR);
        while titles.len() >= MOST_PEOPLE {
            let Some(oldest) = titles.iter().min_by_key(|(_, titles)| titles.read_at).map(|(person, _)| person.clone()) else { break };
            titles.remove(&oldest);
        }
        titles.insert(person, read.clone());
        Ok(read)
    }

    /// What `query` means in the library of the person behind `token`, with reasons in `language`.
    pub async fn find(&self, query: &str, token: &str, hidden: &BTreeSet<String>, language: &str) -> Result<Found, WriteError> {
        let query = tidy(query);
        let key = format!("{} {language} {} {}", hash_token(token), hidden.iter().cloned().collect::<Vec<_>>().join(","), query.to_lowercase());
        if let Some(kept) = self.found.get(&key) {
            return Ok(kept);
        }
        let titles = self.titles(token, hidden).await?;
        let mut found = self.search(&query, &titles, language).await?;
        if let Some(best) = found.matches.first_mut().filter(|best| best.kind != "show" && best.sure != Sure::Maybe) {
            best.moment = self.moment(&best.rating_key, &query, token).await.unwrap_or_else(|error| {
                tracing::warn!(%error, "could not find the moment a search describes");
                None
            });
        }
        self.found.keep(key, found.clone());
        Ok(found)
    }

    async fn search(&self, query: &str, titles: &Titles, language: &str) -> Result<Found, WriteError> {
        let room = self.brain.dialogue_budget(PICK_TOKENS).min(MOST_SYNOPSES);
        let heads = titles.heads(&titles.ranking.scores(query), room);
        let list = heads.iter().enumerate().map(|(place, index)| format!("{}. {}", place + 1, titles.all[*index].name)).collect::<Vec<_>>().join("\n");
        let read = self.ask(READ_SYSTEM, &format!("Library:\n{list}\n\nWhat they typed: {query}"), READ_TOKENS).await?;
        let mut named = named_in(&read["titles"], &heads);
        named.truncate(MOST_TITLES);
        let words: Vec<&str> = read["words"].as_array().into_iter().flatten().filter_map(Value::as_str).take(20).collect();
        let scores = titles.ranking.scores(&format!("{query} {}", words.join(" ")));
        let said = self.said(query, titles);
        let candidates = titles.candidates(&named, &said, &scores, room);
        let outside = outside_in(&read["outside"], &titles.all);
        if candidates.is_empty() {
            return Ok(Found { matches: Vec::new(), similar: Vec::new(), outside });
        }
        let shown = candidates
            .iter()
            .enumerate()
            .map(|(place, index)| {
                let heard = said.iter().find(|(found, _)| found == index).map(|(_, lines)| format!(" Said in it: \"{lines}\"")).unwrap_or_default();
                format!("{}. {}: {}{heard}", place + 1, titles.all[*index].name, titles.all[*index].synopsis)
            })
            .collect::<Vec<_>>()
            .join("\n");
        let spoken = language_name(language).unwrap_or("English");
        let prompt = format!("Candidates:\n{shown}\n\nWhat they typed: {query}\n\nWrite each reason in {spoken}.");
        let mut picked = self.ask(PICK_SYSTEM, &prompt, PICK_TOKENS).await?;
        let mut matches = matches_in(&picked, &candidates, &titles.all);
        let quick = matches.first().is_some_and(|best| best.sure == Sure::Yes);
        if !quick {
            if let Ok(Ok(weighed)) = tokio::time::timeout(WEIGH_WITHIN, self.brain.ask_json_thinking(PICK_SYSTEM, &prompt, PICK_TOKENS)).await {
                matches = matches_in(&weighed, &candidates, &titles.all);
                picked = weighed;
            }
        }
        let similar = similar_in(&picked, &candidates, &titles.all, &matches);
        tracing::debug!(
            named = named.len(),
            said = said.len(),
            candidates = candidates.len(),
            matches = matches.len(),
            quick,
            ?words,
            "looked for a described title"
        );
        let outside = if matches.iter().any(|found| found.sure == Sure::Yes) { Vec::new() } else { outside };
        Ok(Found { matches, similar, outside })
    }

    /// The dialogue of an item the background reading has not come to. A slow drive keeps nobody waiting: past the time an
    /// answer has for it the reading goes on by itself, and the next search has it.
    async fn read_now(&self, item: &Item, token: &str) -> Vec<Line> {
        if self.writer.is_out_of_reach(item) {
            return Vec::new();
        }
        let (writer, transcripts, item, token) = (self.writer.clone(), self.transcripts.clone(), item.clone(), token.to_string());
        let reading = tokio::spawn(async move {
            let lines = writer.quick_dialogue(&item, &token).await.unwrap_or_default();
            if let Err(error) = transcripts.keep(&item.rating_key, item.updated_at.unwrap_or(0), &lines) {
                tracing::warn!(%error, "could not keep the dialogue of a title");
            }
            lines
        });
        tokio::time::timeout(DIALOGUE_WITHIN, reading).await.ok().and_then(Result::ok).unwrap_or_default()
    }

    /// Where in an episode or film the thing `query` describes happens, from its dialogue; nothing when it describes no
    /// one moment or the video has no text subtitles that are quick to read.
    async fn moment(&self, rating_key: &str, query: &str, token: &str) -> Result<Option<Moment>, WriteError> {
        let item = self.plex.item(rating_key, token).await?;
        let updated = item.updated_at.unwrap_or(0);
        let lines = match self.transcripts.lines(rating_key, updated)? {
            Some(lines) => lines,
            None => self.read_now(&item, token).await,
        };
        if lines.is_empty() {
            return Ok(None);
        }
        let transcript = dialogue::transcript(&dialogue::fit(lines.clone(), self.brain.dialogue_budget(MOMENT_TOKENS)));
        let title = Title::from(item);
        let prompt = format!("{}: {}\n\nDialogue:\n{transcript}\n\nWhat they remember: {query}", title.name, title.synopsis);
        Ok(moment_at(&self.ask(MOMENT_SYSTEM, &prompt, MOMENT_TOKENS).await?, &lines))
    }
}

/// A search as the model reads it: one line, cut to what is read.
fn tidy(query: &str) -> String {
    query.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(MOST_CHARS).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::brain::testing::{start, Service};
    use crate::config::Config;
    use crate::store::Store;
    use axum::extract::Path;
    use axum::http::Uri;
    use axum::routing::get;
    use axum::{Json, Router};
    use serde_json::json;

    fn title(rating_key: &str, kind: &str, name: &str, synopsis: &str) -> Title {
        Title { rating_key: rating_key.into(), kind: kind.into(), name: name.into(), synopsis: synopsis.into(), ..Title::default() }
    }

    fn library() -> Vec<Title> {
        vec![
            title("1", "movie", "Troy (2004)", "A war over Helen."),
            title("2", "show", "The Office (2005)", "Paper."),
            title("3", "movie", "Up (2009)", "Balloons."),
        ]
    }

    #[test]
    fn takes_only_numbers_it_offered_each_once() {
        assert_eq!(named_in(&json!([2, "1", 2, 0, 9, -1, null]), &[7, 5]), [5, 7]);
        assert_eq!(named_in(&json!("no list"), &[7]), Vec::<usize>::new());
        let picked =
            json!({"matches": [{"number": 2, "sure": "yes", "reason": " Paper. "}, {"number": 2}, {"number": 40}, {"number": 1}], "similar": [1, 3, 3]});
        let titles = library();
        let matches = matches_in(&picked, &[0, 1, 2], &titles);
        assert_eq!(
            matches.iter().map(|found| (found.rating_key.as_str(), found.sure, found.reason.as_str())).collect::<Vec<_>>(),
            [("2", Sure::Yes, "Paper."), ("1", Sure::Maybe, "")]
        );
        assert_eq!(similar_in(&picked, &[0, 1, 2], &titles, &matches), [Similar { rating_key: "3".into(), kind: "movie".into() }]);
    }

    #[test]
    fn names_only_what_the_library_lacks() {
        let outside = outside_in(
            &json!([{"title": "troy", "year": 2004}, {"title": "Inception", "year": 2010, "kind": "movie"}, {"title": " ", "kind": "show"}, {"title": "Lost", "year": 20, "kind": "show"}]),
            &library(),
        );
        assert_eq!(
            outside,
            [Outside { title: "Inception".into(), year: Some(2010), kind: "movie".into() }, Outside { title: "Lost".into(), year: None, kind: "show".into() }]
        );
    }

    #[test]
    fn a_moment_is_a_real_line_and_starts_a_little_before_it() {
        let lines = [Line { start_ms: 4_000, text: "Hi.".into() }, Line { start_ms: 65_500, text: "Oh, burning!".into() }];
        assert_eq!(moment_at(&json!({"at": "1:05"}), &lines), Some(Moment { start_ms: 59_500, line: "Oh, burning!".into() }));
        assert_eq!(moment_at(&json!({"at": "0:04"}), &lines).unwrap().start_ms, 0);
        assert_eq!(moment_at(&json!({"at": "50:00"}), &lines), None);
        assert_eq!(moment_at(&json!({"at": null}), &lines), None);
    }

    #[test]
    fn only_a_model_on_the_owners_network_is_searched_with() {
        let model = |url: &str| Model { url: url.into(), name: "m".into(), context: 8192 };
        assert!(Finder::may_use(&model("http://127.0.0.1:8081/v1")));
        assert!(!Finder::may_use(&model("https://openrouter.ai/api/v1")));
    }

    /// A Plex server with a film library, a show library of two episodes and a hidden library.
    async fn plex() -> Plex {
        let show = json!({"ratingKey": "20", "type": "show", "title": "The Office", "year": 2005});
        let episode = |key: &str, index: i64, title: &str, summary: &str| json!({"ratingKey": key, "type": "episode", "title": title, "grandparentTitle": "The Office", "grandparentRatingKey": "20", "parentIndex": 5, "index": index, "summary": summary, "updatedAt": 7});
        let party = episode("21", 10, "Moroccan Christmas", "Phyllis throws a party and Meredith's hair catches fire.");
        let other = episode("22", 11, "The Duel", "Two men fight in a car park.");
        let wrap = |items: Vec<Value>| json!({"MediaContainer": {"Metadata": items}});
        let listed = {
            let (party, other) = (party.clone(), other.clone());
            move |Path(section): Path<String>, uri: Uri| {
                let query = uri.query().unwrap_or_default().to_string();
                let items = match section.as_str() {
                    "1" => vec![json!({"ratingKey": "10", "type": "movie", "title": "Troy", "year": 2004, "summary": "A war over Helen."})],
                    "2" if query.contains("type=2&") => vec![show.clone()],
                    "2" => vec![party.clone(), other.clone()],
                    _ => vec![json!({"ratingKey": "90", "type": "movie", "title": "Secret hair fire", "summary": "Hair catches fire."})],
                };
                std::future::ready(Json(wrap(items)))
            }
        };
        let sections = json!({"MediaContainer": {"Directory": [{"key": "1", "type": "movie", "title": "Films"}, {"key": "2", "type": "show", "title": "Shows"}, {"key": "3", "type": "movie", "title": "Hidden"}]}});
        let router = Router::new()
            .route("/library/sections", get(move || std::future::ready(Json(sections.clone()))))
            .route("/library/sections/{section}/all", get(listed))
            .route("/library/metadata/{key}", get(move || std::future::ready(Json(wrap(vec![party.clone()])))));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        Plex::new(&url, "test")
    }

    /// A model that finds the party by its number, whatever number it was given.
    async fn model() -> Service {
        let number = |text: &str, name: &str| text.lines().find(|line| line.contains(name)).and_then(|line| line.split('.').next()?.trim().parse::<u64>().ok());
        start(
            &["m"],
            Arc::new(move |received| {
                let body = &received.last().unwrap().body;
                let text = body["messages"].as_array().unwrap().last().unwrap()["content"].as_str().unwrap().to_string();
                let answer = if text.contains("Dialogue:") {
                    json!({"at": "9:31"})
                } else if text.starts_with("Library:") {
                    json!({"titles": [number(&text, "The Office")], "words": ["hair", "fire"], "outside": [{"title": "Backdraft", "year": 1991, "kind": "movie"}]})
                } else {
                    json!({"matches": [{"number": number(&text, "Moroccan"), "sure": "yes", "reason": "Her hair burns."}], "similar": [number(&text, "The Duel")]})
                };
                (200, Vec::new(), json!({"choices": [{"message": {"content": answer.to_string()}, "finish_reason": "stop"}]}))
            }),
        )
        .await
    }

    #[tokio::test]
    async fn finds_the_episode_its_scene_and_others_like_it_and_asks_once() {
        let service = model().await;
        let plex = plex().await;
        let brain = || Brain::new(Model { url: service.url.clone(), name: "m".into(), context: 32_768 });
        let transcripts = Arc::new(Transcripts::in_memory().unwrap());
        transcripts.keep("21", 7, &[Line { start_ms: 1_000, text: "Welcome.".into() }, Line { start_ms: 571_000, text: "Oh, burning!".into() }]).unwrap();
        let writer = Writer { plex: plex.clone(), brain: brain(), store: Arc::new(Store::in_memory().unwrap()), config: Arc::new(Config::new("test")) };
        let finder = Finder::new(plex, brain(), Arc::new(writer), transcripts);
        let hidden = BTreeSet::from(["3".to_string()]);
        let found = finder.find("  meredith's hair   catches fire ", "token", &hidden, "en").await.unwrap();
        assert_eq!(
            found,
            Found {
                matches: vec![Match {
                    rating_key: "21".into(),
                    kind: "episode".into(),
                    sure: Sure::Yes,
                    reason: "Her hair burns.".into(),
                    moment: Some(Moment { start_ms: 565_000, line: "Oh, burning!".into() })
                }],
                similar: vec![Similar { rating_key: "22".into(), kind: "episode".into() }],
                outside: Vec::new(),
            }
        );
        let sent = service.received.lock().unwrap().clone();
        assert_eq!(sent.len(), 3);
        assert!(sent.iter().all(|request| !request.body.to_string().contains("Secret")), "a hidden library is never read");
        assert_eq!(finder.find("Meredith's hair catches fire", "token", &hidden, "en").await.unwrap(), found);
        assert_eq!(service.received.lock().unwrap().len(), 3);
    }
}
