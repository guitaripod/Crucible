//! The fight card the apps draw for a researched event: every bout in its segment and order, with each fighter's
//! photo, flag, rank, nickname, record going into the event and tale of the tape. For a UFC event it comes from the
//! UFC's own event page and live-stats feed, which takes about a second and no model; for anything else it is built
//! from the lineup research wrote. Results never leave this module: the feed's outcomes, methods, scores and tracking
//! are not read, and records are counted back to what they were before the event.

use std::collections::HashMap;
use std::sync::LazyLock;
use std::time::Duration;

use futures_util::stream::{self, StreamExt};
use jiff::civil::Date;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::record::Record;
use super::release::{EARLY_PRELIMS_PART, FULL_EVENT_PART, MAIN_CARD, PRELIMS_PART};

const UFC_SITE: &str = "https://www.ufc.com";
const UFC_LIVE_STATS: &str = "https://d29dxerjsp82wz.cloudfront.net/api/v3/event/live";
const USER_AGENT: &str = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36";
const ATHLETES_AT_ONCE: usize = 8;
/// How many days a card fetched before or on the event's day stays before it is fetched again, as bouts still change.
pub const FRESH_DAYS_BEFORE_EVENT: i64 = 1;

/// One fighter as the card shows them going into the bout.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Fighter {
    pub name: String,
    pub first_name: String,
    pub last_name: String,
    pub nickname: Option<String>,
    /// Wins, losses and draws going into the event, "24-6-0", when they could be counted back for certain.
    pub record: Option<String>,
    /// "#9", or "C" for the champion, as the promotion ranked them for the event.
    pub rank: Option<String>,
    pub country: Option<String>,
    pub flag_url: Option<String>,
    pub born: Option<String>,
    pub fighting_out_of: Option<String>,
    /// Age on the day of the event.
    pub age: Option<i64>,
    /// Inches.
    pub height: Option<f64>,
    /// Inches.
    pub reach: Option<f64>,
    pub stance: Option<String>,
    /// The standing photo the promotion shot for this event, red corner facing right and blue facing left.
    pub image_url: Option<String>,
    pub profile_url: Option<String>,
}

/// One bout of the card.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct CardBout {
    pub weight_class: String,
    /// The belt at stake, "UFC Middleweight Title", for a title bout.
    pub title: Option<String>,
    pub rounds: Option<i64>,
    pub red: Fighter,
    pub blue: Fighter,
}

/// A part of the card with its own start and broadcaster: the main card, the prelims or the early prelims.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Segment {
    /// The part as the library names it: "Main card", "Prelims", "Early prelims", or "Full event" when the card has none.
    pub part: String,
    pub start: Option<String>,
    pub broadcaster: Option<String>,
    pub bouts: Vec<CardBout>,
}

/// The whole card of an event.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Card {
    /// `ufc` when the promotion's own feed filled it, `research` when it comes from the researched lineup.
    pub source: String,
    pub event: String,
    pub league: String,
    pub date: String,
    pub start: Option<String>,
    pub venue: String,
    pub city: String,
    pub country: String,
    pub segments: Vec<Segment>,
    pub source_url: Option<String>,
    /// When the server fetched it, Unix seconds.
    pub fetched: i64,
}

#[derive(Debug, thiserror::Error)]
pub enum CardError {
    #[error("{0} did not answer: {1}")]
    Unreachable(&'static str, String),
    #[error("{0} answered {1}")]
    Status(&'static str, u16),
    #[error("ufc.com has no page for this event")]
    NoEventPage,
    #[error("the UFC feed describes a different event ({0})")]
    OtherEvent(String),
    #[error("the UFC feed could not be read")]
    Shape,
}

/// Where a card is kept in the event store, so every part of an event shares one fetch.
pub fn store_key(record: &Record) -> String {
    format!("card:{}:{}:{}", record.league.trim().to_lowercase(), record.date.trim(), record.event_number.as_deref().unwrap_or(record.event.trim()).to_lowercase())
}

/// Whether the promotion's own feed can fill this record's card.
pub fn is_ufc(record: &Record) -> bool {
    let league = record.league.trim().to_lowercase();
    league == "ufc" || league == "ultimate fighting championship"
}

/// The ufc.com event pages that may hold this event, best guess first: a page among the research's sources, then the
/// page a numbered event has ("ufc-334"), then the dated page Fight Nights have ("ufc-fight-night-december-05-2026").
pub fn ufc_event_pages(record: &Record) -> Vec<String> {
    static NUMBERED: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)^UFC\s+(\d{2,4})$").expect("numbered pattern"));
    let mut pages: Vec<String> = record
        .sources
        .iter()
        .filter_map(|source| source.split_once("ufc.com/event/").map(|(_, slug)| slug.split(['?', '#', '/']).next().unwrap_or_default().to_string()))
        .filter(|slug| !slug.is_empty())
        .map(|slug| format!("{UFC_SITE}/event/{slug}"))
        .collect();
    if let Some(number) = record.event_number.as_deref().and_then(|number| NUMBERED.captures(number.trim())).map(|found| found[1].to_string()) {
        pages.push(format!("{UFC_SITE}/event/ufc-{number}"));
    }
    if let Ok(date) = record.date.trim().parse::<Date>() {
        const MONTHS: [&str; 12] = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"];
        let month = MONTHS[(date.month() - 1) as usize];
        pages.push(format!("{UFC_SITE}/event/ufc-fight-night-{month}-{:02}-{}", date.day(), date.year()));
    }
    let mut seen = std::collections::HashSet::new();
    pages.retain(|page| seen.insert(page.clone()));
    pages
}

/// What the event page adds for one bout: the ranks, flags, photos and profile pages of both corners.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct PageCorner {
    pub rank: Option<String>,
    pub country: Option<String>,
    pub flag_url: Option<String>,
    pub image_url: Option<String>,
    pub profile_url: Option<String>,
}

/// The event page read for the feed's id and, per fight id, the red and blue corners.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct EventPage {
    pub event_id: Option<String>,
    pub fights: HashMap<i64, (PageCorner, PageCorner)>,
}

/// Reads a ufc.com event page. Only the fight listing's own markup is read, never its result fields.
pub fn read_event_page(html: &str) -> EventPage {
    static EVENT_ID: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#""event_fmid"\s*:\s*"(\d+)""#).expect("event id pattern"));
    static FIGHT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<div class="c-listing-fight" data-fmid="(\d+)""#).expect("fight pattern"));
    let event_id = EVENT_ID.captures(html).map(|found| found[1].to_string());
    let starts: Vec<(usize, i64)> = FIGHT.captures_iter(html).filter_map(|found| Some((found.get(0)?.start(), found[1].parse().ok()?))).collect();
    let mut fights = HashMap::new();
    for (index, (start, id)) in starts.iter().enumerate() {
        let end = starts.get(index + 1).map_or(html.len(), |(next, _)| *next);
        fights.entry(*id).or_insert_with(|| read_fight(&html[*start..end]));
    }
    EventPage { event_id, fights }
}

fn read_fight(block: &str) -> (PageCorner, PageCorner) {
    static RANKS_ROW: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?s)c-listing-fight__ranks-row">(.*?)c-listing-fight__banner"#).expect("ranks row pattern"));
    static RANK: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?s)c-listing-fight__corner-rank">\s*(?:<span>\s*([^<]*?)\s*</span>)?\s*</div>"#).expect("rank pattern"));
    let ranks: Vec<Option<String>> = RANKS_ROW
        .captures(block)
        .map(|row| RANK.captures_iter(&row[1]).map(|rank| rank.get(1).map(|text| text.as_str().trim().to_string()).filter(|text| !text.is_empty())).collect())
        .unwrap_or_default();
    let corner = |side: &str, rank: Option<String>| {
        let image = Regex::new(&format!(r#"(?s)c-listing-fight__corner-image--{side}">.*?<img src="([^"]+)""#)).ok().and_then(|pattern| pattern.captures(block)).map(|found| found[1].to_string());
        let profile = Regex::new(&format!(r#"(?s)c-listing-fight__corner-name--{side}">\s*<a href="([^"]+)""#)).ok().and_then(|pattern| pattern.captures(block)).map(|found| found[1].to_string());
        let country = Regex::new(&format!(r#"(?s)c-listing-fight__country--{side}">\s*(?:<img alt="[^"]*" src="([^"]+)"\s*/>)?\s*<div class="c-listing-fight__country-text">([^<]*)</div>"#))
            .ok()
            .and_then(|pattern| pattern.captures(block));
        PageCorner {
            rank,
            country: country.as_ref().and_then(|found| found.get(2)).map(|text| decode(text.as_str().trim())).filter(|text| !text.is_empty()),
            flag_url: country.as_ref().and_then(|found| found.get(1)).map(|url| url.as_str().to_string()),
            image_url: image.filter(|url| !url.contains("silhouette")),
            profile_url: profile,
        }
    };
    let mut ranks = ranks.into_iter();
    let red = corner("red", ranks.next().flatten());
    let blue = corner("blue", ranks.next().flatten());
    (red, blue)
}

fn decode(text: &str) -> String {
    text.replace("&amp;", "&").replace("&#039;", "'").replace("&quot;", "\"").replace("&apos;", "'")
}

/// The card the UFC's live-stats feed describes, with the event page's ranks, flags and photos laid over each bout.
/// The feed's results, scores, referees' calls and fight tracking are never read.
pub fn card_from_feed(feed: &Value, page: &EventPage, event_date: Date) -> Option<Card> {
    let event = feed.get("LiveEventDetail")?;
    let location = event.get("Location").cloned().unwrap_or(Value::Null);
    let text = |value: &Value, key: &str| value.get(key).and_then(Value::as_str).map(str::trim).filter(|text| !text.is_empty()).map(str::to_string);
    let mut fights: Vec<&Value> = event.get("FightCard")?.as_array()?.iter().collect();
    fights.sort_by_key(|fight| fight.get("FightOrder").and_then(Value::as_i64).unwrap_or(i64::MAX));
    let mut segments: Vec<Segment> = Vec::new();
    for fight in fights {
        let part = match fight.get("CardSegment").and_then(Value::as_str).unwrap_or("") {
            "Main" => MAIN_CARD,
            "Prelims1" => PRELIMS_PART,
            "Prelims2" => EARLY_PRELIMS_PART,
            _ => FULL_EVENT_PART,
        };
        let id = fight.get("FightId").and_then(Value::as_i64).unwrap_or_default();
        let (red_page, blue_page) = page.fights.get(&id).cloned().unwrap_or_default();
        let fighters = fight.get("Fighters").and_then(Value::as_array).cloned().unwrap_or_default();
        let in_corner = |corner: &str| fighters.iter().find(|fighter| fighter.get("Corner").and_then(Value::as_str) == Some(corner)).cloned();
        let (Some(red), Some(blue)) = (in_corner("Red"), in_corner("Blue")) else { continue };
        let weight = fight.get("WeightClass").cloned().unwrap_or(Value::Null);
        let mut weight_class = text(&weight, "Description").unwrap_or_default();
        if let Some(catch) = weight.get("CatchWeight").and_then(|value| value.as_f64().or_else(|| value.as_str().and_then(|text| text.parse().ok()))) {
            weight_class = format!("Catchweight {catch:.0} lb");
        }
        let title = fight
            .get("Accolades")
            .and_then(Value::as_array)
            .and_then(|accolades| accolades.iter().find(|accolade| accolade.get("Type").and_then(Value::as_str) == Some("Belt")))
            .and_then(|belt| text(belt, "Name"));
        let bout = CardBout {
            weight_class,
            title,
            rounds: fight.get("RuleSet").and_then(|rules| rules.get("PossibleRounds")).and_then(Value::as_i64),
            red: fighter_from_feed(&red, red_page, event_date),
            blue: fighter_from_feed(&blue, blue_page, event_date),
        };
        match segments.iter_mut().find(|segment| segment.part == part) {
            Some(segment) => segment.bouts.push(bout),
            None => segments.push(Segment {
                part: part.to_string(),
                start: text(fight, "CardSegmentStartTime"),
                broadcaster: text(fight, "CardSegmentBroadcaster"),
                bouts: vec![bout],
            }),
        }
    }
    if segments.is_empty() {
        return None;
    }
    segments.sort_by_key(|segment| match segment.part.as_str() {
        MAIN_CARD => 0,
        PRELIMS_PART => 1,
        EARLY_PRELIMS_PART => 2,
        _ => 3,
    });
    Some(Card {
        source: "ufc".into(),
        event: text(event, "Name").unwrap_or_default(),
        league: "UFC".into(),
        date: event_date.to_string(),
        start: text(event, "StartTime"),
        venue: text(&location, "Venue").unwrap_or_default(),
        city: [text(&location, "City"), text(&location, "State")].into_iter().flatten().fold(String::new(), |joined, part| {
            if joined.is_empty() {
                part
            } else if joined == part {
                joined
            } else {
                format!("{joined}, {part}")
            }
        }),
        country: text(&location, "Country").unwrap_or_default(),
        segments,
        source_url: None,
        fetched: 0,
    })
}

fn fighter_from_feed(fighter: &Value, page: PageCorner, event_date: Date) -> Fighter {
    let text = |value: Option<&Value>, key: &str| value.and_then(|value| value.get(key)).and_then(Value::as_str).map(str::trim).filter(|text| !text.is_empty()).map(str::to_string);
    let name = fighter.get("Name");
    let first = text(name, "FirstName").unwrap_or_default();
    let last = text(name, "LastName").unwrap_or_default();
    let place = |key: &str| {
        let value = fighter.get(key);
        let parts: Vec<String> = [text(value, "City"), text(value, "Country")].into_iter().flatten().collect();
        (!parts.is_empty()).then(|| parts.join(", "))
    };
    let age = text(Some(fighter), "DOB").and_then(|born| born.parse::<Date>().ok()).map(|born| {
        let mut years = i64::from(event_date.year() - born.year());
        if (event_date.month(), event_date.day()) < (born.month(), born.day()) {
            years -= 1;
        }
        years
    });
    let inches = |key: &str| fighter.get(key).and_then(Value::as_f64).filter(|inches| *inches > 0.0);
    Fighter {
        name: [first.as_str(), last.as_str()].iter().filter(|part| !part.is_empty()).copied().collect::<Vec<_>>().join(" "),
        first_name: first,
        last_name: last,
        nickname: text(name, "NickName"),
        record: None,
        rank: page.rank,
        country: page.country.or_else(|| text(fighter.get("Born"), "Country")),
        flag_url: page.flag_url,
        born: place("Born"),
        fighting_out_of: place("FightingOutOf"),
        age,
        height: inches("Height"),
        reach: inches("Reach"),
        stance: text(Some(fighter), "Stance"),
        image_url: page.image_url,
        profile_url: page.profile_url.or_else(|| text(Some(fighter), "UFCLink")),
    }
}

/// What a fighter's ufc.com profile says: the record as it stands now, and the dated results it lists, newest first.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Profile {
    pub record: Option<(i64, i64, i64)>,
    pub results: Vec<(Date, Outcome)>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    Win,
    Loss,
    Draw,
    NoContest,
    Unknown,
}

/// Reads a ufc.com athlete page for its record and the outcome of each fight it lists, for `slug`'s corner.
pub fn read_profile(html: &str, slug: &str) -> Profile {
    static RECORD: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"hero-profile__division-body\x22>\s*(\d+)-(\d+)-(\d+)\s*\(W-L-D\)").expect("record pattern"));
    static RESULT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<article class="c-card-event--athlete-results">"#).expect("result pattern"));
    static IMAGE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?s)c-card-event--athlete-results__(?:red|blue)-image ([a-z-]*)">.*?<a href="[^"]*/athlete/([^"/?#]+)""#).expect("image pattern")
    });
    static DATE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"c-card-event--athlete-results__date">\s*([A-Za-z]{3})[a-z]*\.?\s+(\d{1,2}),\s+(\d{4})"#).expect("date pattern"));
    let record = RECORD.captures(html).and_then(|found| Some((found[1].parse().ok()?, found[2].parse().ok()?, found[3].parse().ok()?)));
    let starts: Vec<usize> = RESULT.find_iter(html).map(|found| found.start()).collect();
    let mut results = Vec::new();
    for (index, start) in starts.iter().enumerate() {
        let block = &html[*start..starts.get(index + 1).copied().unwrap_or(html.len())];
        let Some(date) = DATE.captures(block).and_then(|found| month_date(&found[1], &found[2], &found[3])) else { continue };
        let outcome = IMAGE
            .captures_iter(block)
            .find(|found| found[2].eq_ignore_ascii_case(slug))
            .map(|found| match found[1].trim() {
                "win" => Outcome::Win,
                "loss" => Outcome::Loss,
                "draw" => Outcome::Draw,
                "nc" | "no-contest" | "no_contest" => Outcome::NoContest,
                _ => Outcome::Unknown,
            })
            .unwrap_or(Outcome::Unknown);
        results.push((date, outcome));
    }
    Profile { record, results }
}

fn month_date(month: &str, day: &str, year: &str) -> Option<Date> {
    const MONTHS: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
    let month = MONTHS.iter().position(|name| month.to_lowercase().starts_with(name))? as i8 + 1;
    Date::new(year.parse().ok()?, month, day.parse().ok()?).ok()
}

/// How many results an athlete page lists before it pages; a shorter list is the athlete's whole UFC history.
const RESULTS_PER_PAGE: usize = 3;

/// The record going into an event on `event_date`: the profile's record less every fight it lists from the day before
/// the event on. Nothing when that cannot be certain: no record, an outcome it cannot read in that window, or a full
/// page of results that never reaches back before the event, so a fight since may be on the next page.
pub fn record_before(profile: &Profile, event_date: Date) -> Option<String> {
    let (mut wins, mut losses, mut draws) = profile.record?;
    let since = event_date.checked_sub(jiff::Span::new().days(1)).ok()?;
    let mut reaches_before = false;
    for (date, outcome) in &profile.results {
        if *date < since {
            reaches_before = true;
            continue;
        }
        match outcome {
            Outcome::Win => wins -= 1,
            Outcome::Loss => losses -= 1,
            Outcome::Draw => draws -= 1,
            Outcome::NoContest => {}
            Outcome::Unknown => return None,
        }
    }
    let listed_since = profile.results.iter().any(|(date, _)| *date >= since);
    if (listed_since && !reaches_before && profile.results.len() >= RESULTS_PER_PAGE) || wins < 0 || losses < 0 || draws < 0 {
        return None;
    }
    Some(format!("{wins}-{losses}-{draws}"))
}

/// The card built from the lineup research wrote, for an event the promotion's feed does not cover: names, weight
/// classes and rounds as the model found them, with no photos or records.
pub fn card_from_record(record: &Record) -> Option<Card> {
    static ROUNDS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\b(\d)\s*(?:rounds?|rds?)\b").expect("rounds pattern"));
    let mut segments: Vec<Segment> = Vec::new();
    for bout in &record.lineup {
        let Some((red, blue)) = bout.matchup.split_once(" vs. ") else { continue };
        let detail = bout.detail.trim();
        let rounds = ROUNDS.captures(detail).and_then(|found| found[1].parse().ok());
        let first = detail.split(',').next().unwrap_or_default().trim();
        let weight_class = first.strip_suffix(" title").or_else(|| first.strip_suffix(" Title")).unwrap_or(first).trim();
        let title = detail.to_lowercase().contains("title").then(|| format!("{weight_class} Title"));
        let fighter = |name: &str| {
            let name = name.trim().to_string();
            let (first, last) = name.rsplit_once(' ').map_or((String::new(), name.clone()), |(first, last)| (first.to_string(), last.to_string()));
            Fighter { name, first_name: first, last_name: last, ..Fighter::default() }
        };
        let part = bout.part.clone().unwrap_or_else(|| FULL_EVENT_PART.to_string());
        let card_bout = CardBout { weight_class: weight_class.to_string(), title, rounds, red: fighter(red), blue: fighter(blue) };
        match segments.iter_mut().find(|segment| segment.part == part) {
            Some(segment) => segment.bouts.push(card_bout),
            None => segments.push(Segment { part, start: None, broadcaster: None, bouts: vec![card_bout] }),
        }
    }
    if segments.is_empty() {
        return None;
    }
    let (city, country) = record.city.rsplit_once(", ").map_or((record.city.clone(), String::new()), |(city, country)| (city.to_string(), country.to_string()));
    Some(Card {
        source: "research".into(),
        event: record.event_title(),
        league: record.league.clone(),
        date: record.date.clone(),
        start: None,
        venue: record.venue.clone(),
        city,
        country,
        segments,
        source_url: None,
        fetched: 0,
    })
}

/// Fetches UFC cards from the promotion's site and feed.
#[derive(Clone)]
pub struct UfcCards {
    http: reqwest::Client,
}

impl Default for UfcCards {
    fn default() -> Self {
        Self::new()
    }
}

impl UfcCards {
    pub fn new() -> Self {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(20))
            .connect_timeout(Duration::from_secs(6))
            .user_agent(USER_AGENT)
            .build()
            .expect("an HTTP client builds");
        Self { http }
    }

    async fn get(&self, site: &'static str, url: &str) -> Result<String, CardError> {
        let response = self.http.get(url).header("Accept-Language", "en").send().await.map_err(|error| CardError::Unreachable(site, error.without_url().to_string()))?;
        if !response.status().is_success() {
            return Err(CardError::Status(site, response.status().as_u16()));
        }
        response.text().await.map_err(|error| CardError::Unreachable(site, error.without_url().to_string()))
    }

    /// The card of the UFC event `record` describes, with every fighter's record counted back to the event. The feed
    /// must place the event within a day of the record's date, so a guessed page for another event is never shown.
    pub async fn card(&self, record: &Record) -> Result<Card, CardError> {
        let event_date: Date = record.date.trim().parse().map_err(|_| CardError::NoEventPage)?;
        let mut found = None;
        for page_url in ufc_event_pages(record) {
            match self.get("ufc.com", &page_url).await {
                Ok(html) => {
                    let page = read_event_page(&html);
                    if page.event_id.is_some() {
                        found = Some((page_url, page));
                        break;
                    }
                }
                Err(CardError::Status(_, 404)) => continue,
                Err(error) => return Err(error),
            }
        }
        let (page_url, page) = found.ok_or(CardError::NoEventPage)?;
        let event_id = page.event_id.clone().ok_or(CardError::NoEventPage)?;
        let feed: Value = serde_json::from_str(&self.get("the UFC feed", &format!("{UFC_LIVE_STATS}/{event_id}.json")).await?).map_err(|_| CardError::Shape)?;
        let starts = feed.pointer("/LiveEventDetail/StartTime").and_then(Value::as_str).and_then(|start| start.get(..10)).and_then(|day| day.parse::<Date>().ok());
        if let Some(day) = starts {
            if (day - event_date).get_days().abs() > 1 {
                return Err(CardError::OtherEvent(day.to_string()));
            }
        }
        let mut card = card_from_feed(&feed, &page, event_date).ok_or(CardError::Shape)?;
        card.source_url = Some(page_url);
        self.count_records_back(&mut card, event_date).await;
        Ok(card)
    }

    /// Fills each fighter's record going into the event from their ufc.com profile, several at once.
    async fn count_records_back(&self, card: &mut Card, event_date: Date) {
        let profiles: Vec<String> = card
            .segments
            .iter()
            .flat_map(|segment| segment.bouts.iter())
            .flat_map(|bout| [&bout.red, &bout.blue])
            .filter_map(|fighter| fighter.profile_url.clone())
            .collect();
        let records: HashMap<String, Option<String>> = stream::iter(profiles)
            .map(|url| async move {
                let slug = url.rsplit('/').next().unwrap_or_default().to_lowercase();
                let address = format!("{UFC_SITE}/athlete/{slug}");
                let record = self.get("ufc.com", &address).await.ok().and_then(|html| record_before(&read_profile(&html, &slug), event_date));
                (url, record)
            })
            .buffer_unordered(ATHLETES_AT_ONCE)
            .collect()
            .await;
        for fighter in card.segments.iter_mut().flat_map(|segment| segment.bouts.iter_mut()).flat_map(|bout| [&mut bout.red, &mut bout.blue]) {
            if let Some(url) = &fighter.profile_url {
                fighter.record = records.get(url).cloned().flatten();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sports::record::Bout;
    use serde_json::json;

    fn date(text: &str) -> Date {
        text.parse().unwrap()
    }

    fn fight_block(id: i64, red: &str, blue: &str, ranks: (&str, &str)) -> String {
        let rank = |text: &str| if text.is_empty() { "<div class=\"js-listing-fight__corner-rank c-listing-fight__corner-rank\">\n</div>".to_string() } else { format!("<div class=\"js-listing-fight__corner-rank c-listing-fight__corner-rank\">\n<span>{text}</span>\n</div>") };
        format!(
            r#"<div class="c-listing-fight" data-fmid="{id}" data-status="">
<div class="c-listing-fight__corner-image--red"><a href="https://www.ufc.com/athlete/{red}"><img src="https://ufc.com/images/{red}_L.png?itok=a" width="185" /></a></div>
<div class="c-listing-fight__ranks-row">{}{}</div>
<div class="c-listing-fight__banner--live hidden">Live now</div>
<div class="c-listing-fight__corner-name c-listing-fight__corner-name--red"><a href="https://www.ufc.com/athlete/{red}"><span>R</span></a></div>
<div class="c-listing-fight__corner-name c-listing-fight__corner-name--blue"><a href="https://www.ufc.com/athlete/{blue}"><span>B</span></a></div>
<div class="c-listing-fight__result-text method">KO/TKO</div>
<div class="c-listing-fight__corner-image--blue"><a href="https://www.ufc.com/athlete/{blue}"><img src="https://ufc.com/images/{blue}_R.png?itok=b" width="185" /></a></div>
<div class="c-listing-fight__country c-listing-fight__country--red">
<img alt="Nigeria Flag" src="https://ufc.com/images/flags/NG.PNG" />
<div class="c-listing-fight__country-text">Nigeria</div>
</div>
<div class="c-listing-fight__country c-listing-fight__country--blue">
<div class="c-listing-fight__country-text">Russia</div>
</div>
</div>"#,
            rank(ranks.0),
            rank(ranks.1)
        )
    }

    #[test]
    fn reads_each_fights_corners_from_the_event_page() {
        let html = format!(
            "<script>{{\"eventLiveStats\":{{\"event_fmid\":\"1352\"}}}}</script>{}{}",
            fight_block(13307, "israel-adesanya", "roman-kopylov", ("#9", "#14")),
            fight_block(13246, "luke-riley", "gabriel-santos", ("", "C"))
        );
        let page = read_event_page(&html);
        assert_eq!(page.event_id.as_deref(), Some("1352"));
        let (red, blue) = &page.fights[&13307];
        assert_eq!(red.rank.as_deref(), Some("#9"));
        assert_eq!(blue.rank.as_deref(), Some("#14"));
        assert_eq!(red.image_url.as_deref(), Some("https://ufc.com/images/israel-adesanya_L.png?itok=a"));
        assert_eq!(blue.profile_url.as_deref(), Some("https://www.ufc.com/athlete/roman-kopylov"));
        assert_eq!(red.country.as_deref(), Some("Nigeria"));
        assert_eq!(red.flag_url.as_deref(), Some("https://ufc.com/images/flags/NG.PNG"));
        assert_eq!(blue.country.as_deref(), Some("Russia"));
        assert_eq!(blue.flag_url, None);
        let (red, blue) = &page.fights[&13246];
        assert_eq!(red.rank, None);
        assert_eq!(blue.rank.as_deref(), Some("C"));
    }

    fn feed() -> Value {
        json!({"LiveEventDetail": {
            "Name": "UFC Fight Night: Adesanya vs. Kopylov",
            "StartTime": "2026-12-05T14:50Z",
            "Status": "Final",
            "Location": {"City": "Riyadh", "State": "Riyadh", "Country": "Saudi Arabia", "Venue": "The Venue"},
            "FightCard": [
                {"FightId": 13246, "FightOrder": 3, "CardSegment": "Prelims1", "CardSegmentStartTime": "2026-12-05T15:00Z", "CardSegmentBroadcaster": "Paramount+",
                 "WeightClass": {"Description": "Featherweight", "CatchWeight": null}, "RuleSet": {"PossibleRounds": 3}, "Accolades": [],
                 "Result": {"Method": "KO/TKO", "EndingRound": 1},
                 "Fighters": [
                    {"Corner": "Blue", "Name": {"FirstName": "Gabriel", "LastName": "Santos", "NickName": null}, "Outcome": {"Outcome": "Loss"}},
                    {"Corner": "Red", "Name": {"FirstName": "Luke", "LastName": "Riley", "NickName": ""}, "Outcome": {"Outcome": "Win"}}]},
                {"FightId": 13307, "FightOrder": 1, "CardSegment": "Main", "CardSegmentStartTime": "2026-12-05T18:00Z", "CardSegmentBroadcaster": "Paramount+",
                 "WeightClass": {"Description": "Middleweight", "CatchWeight": null}, "RuleSet": {"PossibleRounds": 5},
                 "Accolades": [{"Type": "Belt", "Name": "UFC Middleweight Title"}],
                 "Result": {"Method": "Decision - Unanimous", "EndingRound": 5, "FightScores": [{"JudgeId": 1}]},
                 "FightNightTracking": [{"Type": "walkout"}],
                 "Fighters": [
                    {"Corner": "Red", "Name": {"FirstName": "Israel", "LastName": "Adesanya", "NickName": "The Last Stylebender"},
                     "Born": {"City": "Lagos", "Country": "Nigeria"}, "FightingOutOf": {"City": "Auckland", "Country": "New Zealand"},
                     "Record": {"Wins": 24, "Losses": 7}, "DOB": "1989-07-22", "Age": 99, "Stance": "Switch", "Height": 76.0, "Reach": 80.0,
                     "Outcome": {"Outcome": "Loss"}, "KOOfTheNight": false},
                    {"Corner": "Blue", "Name": {"FirstName": "Roman", "LastName": "Kopylov", "NickName": null}, "DOB": "1991-01-21", "Height": 0,
                     "Outcome": {"Outcome": "Win"}}]}
            ]}})
    }

    #[test]
    fn builds_the_card_in_segment_and_bout_order_and_never_carries_a_result() {
        let html = fight_block(13307, "israel-adesanya", "roman-kopylov", ("#9", "#14"));
        let card = card_from_feed(&feed(), &read_event_page(&html), date("2026-12-05")).unwrap();
        assert_eq!(card.event, "UFC Fight Night: Adesanya vs. Kopylov");
        assert_eq!(card.city, "Riyadh");
        assert_eq!(card.country, "Saudi Arabia");
        assert_eq!(card.segments.iter().map(|segment| segment.part.as_str()).collect::<Vec<_>>(), [MAIN_CARD, PRELIMS_PART]);
        let main = &card.segments[0].bouts[0];
        assert_eq!(main.title.as_deref(), Some("UFC Middleweight Title"));
        assert_eq!(main.rounds, Some(5));
        assert_eq!(main.red.name, "Israel Adesanya");
        assert_eq!(main.red.nickname.as_deref(), Some("The Last Stylebender"));
        assert_eq!(main.red.age, Some(37));
        assert_eq!(main.red.born.as_deref(), Some("Lagos, Nigeria"));
        assert_eq!(main.red.rank.as_deref(), Some("#9"));
        assert_eq!(main.red.record, None);
        assert_eq!(main.blue.height, None);
        assert_eq!(main.blue.age, Some(35));
        let prelim = &card.segments[1].bouts[0];
        assert_eq!(prelim.red.name, "Luke Riley");
        assert_eq!(prelim.red.nickname, None);
        assert_eq!(prelim.blue.name, "Gabriel Santos");
        let text = serde_json::to_string(&card).unwrap().to_lowercase();
        for leak in ["outcome", "\"win\"", "\"loss\"", "decision", "ko/tko", "method", "score", "walkout", "final"] {
            assert!(!text.contains(leak), "the card carries {leak}");
        }
    }

    fn profile_html(record: &str, slug: &str, results: &[(&str, &str)]) -> String {
        let mut html = format!("<div class=\"hero-profile__division-body\">{record} (W-L-D)</div>");
        for (day, outcome) in results {
            html.push_str(&format!(
                r#"<article class="c-card-event--athlete-results"><div class="c-card-event--athlete-results__image c-card-event--athlete-results__red-image {outcome}"><a href="https://www.ufc.com/athlete/{slug}"><img/></a></div><div class="c-card-event--athlete-results__image c-card-event--athlete-results__blue-image other"><a href="https://www.ufc.com/athlete/someone-else"><img/></a></div><div class="c-card-event--athlete-results__date">{day}</div></article>"#
            ));
        }
        html
    }

    #[test]
    fn counts_a_record_back_to_the_event_whether_or_not_the_profile_has_caught_up() {
        let event = date("2026-12-05");
        let behind = read_profile(&profile_html("24-7-0", "israel-adesanya", &[("Mar. 28, 2026", "loss"), ("Oct. 5, 2025", "loss")]), "israel-adesanya");
        assert_eq!(record_before(&behind, event).as_deref(), Some("24-7-0"));
        let caught_up = read_profile(&profile_html("24-8-0", "israel-adesanya", &[("Dec. 5, 2026", "loss"), ("Mar. 28, 2026", "loss")]), "israel-adesanya");
        assert_eq!(record_before(&caught_up, event).as_deref(), Some("24-7-0"));
        let later_fights = read_profile(&profile_html("17-5-1", "a", &[("Jan. 10, 2027", "win"), ("Dec. 6, 2026", "draw"), ("May. 1, 2026", "win")]), "a");
        assert_eq!(record_before(&later_fights, event).as_deref(), Some("16-5-0"));
    }

    #[test]
    fn leaves_a_record_out_when_it_cannot_be_certain() {
        let event = date("2026-12-05");
        let never_reaches_back =
            read_profile(&profile_html("16-0-0", "a", &[("Jun. 1, 2027", "win"), ("Feb. 1, 2027", "win"), ("Dec. 5, 2026", "win")]), "a");
        assert_eq!(record_before(&never_reaches_back, event), None);
        let debut_since = read_profile(&profile_html("7-0-0", "a", &[("Feb. 1, 2027", "win"), ("Dec. 5, 2026", "win")]), "a");
        assert_eq!(record_before(&debut_since, event).as_deref(), Some("5-0-0"));
        let unreadable = read_profile(&profile_html("16-0-0", "a", &[("Dec. 5, 2026", "mystery"), ("Mar. 1, 2026", "win")]), "a");
        assert_eq!(record_before(&unreadable, event), None);
        let no_record = read_profile("<html></html>", "a");
        assert_eq!(record_before(&no_record, event), None);
        let debut = read_profile(&profile_html("8-0-0", "a", &[]), "a");
        assert_eq!(record_before(&debut, event).as_deref(), Some("8-0-0"));
    }

    #[test]
    fn guesses_the_event_page_from_sources_number_and_date() {
        let mut record = Record { league: "UFC".into(), event_number: Some("UFC 334".into()), date: "2026-11-14".into(), ..Record::default() };
        assert_eq!(ufc_event_pages(&record), ["https://www.ufc.com/event/ufc-334", "https://www.ufc.com/event/ufc-fight-night-november-14-2026"]);
        record.event_number = Some("UFC Fight Night 295".into());
        record.date = "2026-12-05".into();
        record.sources = vec!["https://www.ufc.com/event/ufc-fight-night-december-05-2026?lang=en".into(), "https://en.wikipedia.org/wiki/x".into()];
        assert_eq!(ufc_event_pages(&record), ["https://www.ufc.com/event/ufc-fight-night-december-05-2026"]);
    }

    #[test]
    fn builds_a_card_from_the_researched_lineup_when_the_promotion_has_no_feed() {
        let record = Record {
            league: "Samourai MMA".into(),
            event: "Samourai MMA 21".into(),
            date: "2026-10-01".into(),
            city: "Paris, France".into(),
            lineup: vec![
                Bout { matchup: "Jean Dupont vs. Ali Kader".into(), detail: "Lightweight title, 5 rounds".into(), part: Some(MAIN_CARD.into()) },
                Bout { matchup: "A vs. B".into(), detail: "Bantamweight".into(), part: Some(PRELIMS_PART.into()) },
                Bout { matchup: "Not a bout".into(), detail: String::new(), part: None },
            ],
            ..Record::default()
        };
        let card = card_from_record(&record).unwrap();
        assert_eq!(card.source, "research");
        assert_eq!((card.city.as_str(), card.country.as_str()), ("Paris", "France"));
        assert_eq!(card.segments.len(), 2);
        let main = &card.segments[0].bouts[0];
        assert_eq!(main.weight_class, "Lightweight");
        assert_eq!(main.title.as_deref(), Some("Lightweight Title"));
        assert_eq!(main.rounds, Some(5));
        assert_eq!((main.red.first_name.as_str(), main.red.last_name.as_str()), ("Jean", "Dupont"));
        assert_eq!(card.segments[1].bouts[0].blue.last_name, "B");
    }
}

#[cfg(test)]
mod live {
    use super::*;

    /// Fetches a real card: `CARD_RECORD=<record json> cargo test live_card -- --ignored --nocapture`.
    #[tokio::test]
    #[ignore]
    async fn live_card() {
        let record: Record = serde_json::from_str(&std::env::var("CARD_RECORD").unwrap()).unwrap();
        let started = std::time::Instant::now();
        let card = UfcCards::new().card(&record).await.unwrap();
        eprintln!("{} ms", started.elapsed().as_millis());
        println!("{}", serde_json::to_string_pretty(&card).unwrap());
    }
}
