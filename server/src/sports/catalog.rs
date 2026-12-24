//! ThePornDB, the catalog of adult scenes and movies that research asks before the web once the owner gives it their
//! API key. It knows each work's title, site, network, release date, performers, description and artwork, and many
//! files by their fingerprint (the OpenSubtitles hash Stash calls oshash), so a file someone fingerprinted is matched
//! exactly and the rest are found by their release names, a site with a date, or a performer with a title. The adult
//! film sites themselves sit behind age gates and scripts that the plain page reader cannot pass.

use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::time::Duration;

use serde::Serialize;
use serde_json::{json, Value};

use crate::converse::tool;

/// Where people open the catalog's pages, which research cites as sources.
pub const SITE: &str = "https://theporndb.net";
/// The page where an account's API keys are made.
pub const KEYS_PAGE: &str = "https://theporndb.net/user/api-tokens";
/// The catalog's API.
const API: &str = "https://api.theporndb.net";
/// The catalog's name, as people know it.
pub const NAME: &str = "ThePornDB";
/// Entries one catalog search hands the model.
const ENTRIES: usize = 8;
/// Performers one search by name returns, enough to see when several share it.
const PERFORMERS: usize = 20;
/// Characters of an entry's description the model reads.
const DESCRIPTION: usize = 400;
/// About how many characters one catalog search's answer takes in the model's window.
pub const ROOM: usize = ENTRIES * (DESCRIPTION + 400);
/// The least time between two requests, so a library of files never floods the catalog.
const SPACING: Duration = Duration::from_millis(700);
/// The longest the catalog's own "try again after" is waited out before research pauses instead.
const LONGEST_WAIT: u64 = 90;
/// Bytes read from each end of a file for its fingerprint.
const FINGERPRINT_CHUNK: u64 = 64 * 1024;

#[derive(Debug, thiserror::Error)]
pub enum CatalogError {
    #[error("ThePornDB does not accept the API key; make a new one at {KEYS_PAGE}")]
    Refused,
    #[error("ThePornDB is limiting requests for now")]
    Busy,
    #[error("ThePornDB did not answer: {0}")]
    Unreachable(String),
    #[error("ThePornDB answered {0}")]
    Status(u16),
    #[error("ThePornDB sent something unexpected")]
    Shape,
}

/// Whether the catalog keeps scenes or movies.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Shelf {
    Scenes,
    Movies,
}

impl Shelf {
    fn path(self) -> &'static str {
        match self {
            Shelf::Scenes => "scenes",
            Shelf::Movies => "movies",
        }
    }

    fn parse(text: &str) -> Shelf {
        if text.trim().to_lowercase().starts_with("movie") {
            Shelf::Movies
        } else {
            Shelf::Scenes
        }
    }
}

/// A scene or movie as the catalog lists it, cut to what research uses.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Entry {
    /// `scene` or `movie`.
    pub kind: String,
    /// The entry's page on the catalog's site.
    pub page: String,
    pub title: String,
    /// The site or studio that released it.
    pub site: String,
    /// The network or parent studio the site belongs to, when it is another.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub network: String,
    pub date: String,
    pub performers: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
    pub description: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub minutes: Option<u32>,
    /// The scene's page on the site that released it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub studio_page: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub poster: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub background: Option<String>,
    /// Each performer's birthday as the catalog gives it (YYYY-MM-DD), for those it knows one of.
    #[serde(skip)]
    pub born: Vec<(String, String)>,
    /// Each performer's face, by the name they are credited under and the name the catalog knows them by.
    #[serde(skip)]
    pub faces: Vec<(String, String)>,
}

/// A performer as the catalog lists them.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Performer {
    /// Their name, and their full name when the catalog has another.
    pub names: Vec<String>,
    /// Other names they went by.
    pub aliases: Vec<String>,
    /// A picture cropped to their face.
    pub face: Option<String>,
}

impl Performer {
    fn read(data: &Value) -> Performer {
        Performer {
            names: ["name", "full_name"].into_iter().map(|key| text(data, key)).filter(|name| !name.is_empty()).collect(),
            aliases: data["aliases"].as_array().into_iter().flatten().filter_map(Value::as_str).map(str::to_string).collect(),
            face: address(data, "face"),
        }
    }
}

/// A name as the catalog's names compare: lower case letters and digits only, without a web address's ending, so
/// "ideepthroat.com", "iDeepThroat" and "I Deep Throat" are one.
pub fn fold(name: &str) -> String {
    let name = name.trim().to_lowercase();
    let name = [".com", ".net", ".xxx"].iter().find_map(|ending| name.strip_suffix(ending)).unwrap_or(&name);
    name.chars().filter(|c| c.is_alphanumeric()).collect()
}

/// A text field of `value` at `key`, trimmed, or empty.
fn text(value: &Value, key: &str) -> String {
    value.get(key).and_then(Value::as_str).map(str::trim).unwrap_or("").to_string()
}

/// An address at `key` when it is one.
fn address(value: &Value, key: &str) -> Option<String> {
    value.get(key).and_then(Value::as_str).map(str::trim).filter(|url| url.starts_with("https://") || url.starts_with("http://")).map(str::to_string)
}

impl Entry {
    /// The entry the catalog's JSON describes, or none without a title or a way to open it.
    pub fn read(data: &Value) -> Option<Entry> {
        let title = text(data, "title");
        let kind = match text(data, "type").to_lowercase().as_str() {
            "movie" => "movie",
            "jav" => "jav",
            _ => "scene",
        };
        let slug = Some(text(data, "slug")).filter(|slug| !slug.is_empty()).or_else(|| {
            data.get("id").and_then(|id| id.as_str().map(str::to_string).or_else(|| id.as_i64().map(|id| id.to_string()))).filter(|id| !id.is_empty())
        })?;
        if title.is_empty() {
            return None;
        }
        let shelf = match kind {
            "movie" => "movies",
            "jav" => "jav",
            _ => "scenes",
        };
        let site = &data["site"];
        let site_name = text(site, "name");
        let network = [&site["network"], &site["parent"]]
            .into_iter()
            .map(|owner| text(owner, "name"))
            .find(|name| !name.is_empty() && !name.eq_ignore_ascii_case(&site_name))
            .unwrap_or_default();
        let mut performers: Vec<String> = Vec::new();
        let mut born = Vec::new();
        let mut faces = Vec::new();
        for performer in data["performers"].as_array().into_iter().flatten() {
            let name = Some(text(&performer["parent"], "name")).filter(|name| !name.is_empty()).unwrap_or_else(|| text(performer, "name"));
            if let Some(face) = address(&performer["parent"], "face") {
                faces.extend([text(performer, "name"), name.clone()].into_iter().filter(|name| !name.is_empty()).map(|name| (name, face.clone())));
            }
            if !name.is_empty() && !performers.iter().any(|known| known.eq_ignore_ascii_case(&name)) {
                let birthday = Some(text(&performer["parent"]["extras"], "birthday"))
                    .filter(|day| super::record::parse_date(day).is_some())
                    .or_else(|| Some(text(&performer["extra"], "birthday")).filter(|day| super::record::parse_date(day).is_some()));
                born.extend(birthday.map(|day| (name.clone(), day)));
                performers.push(name);
            }
        }
        let tags = data["tags"].as_array().into_iter().flatten().map(|tag| text(tag, "name")).filter(|name| !name.is_empty()).take(12).collect();
        let description: String = text(data, "description").split_whitespace().collect::<Vec<_>>().join(" ").chars().take(DESCRIPTION).collect();
        let poster = address(data, "poster").or_else(|| address(&data["posters"], "large")).or_else(|| address(data, "image"));
        let background = address(&data["background"], "large").or_else(|| address(&data["background"], "full")).or_else(|| address(data, "image"));
        let minutes = data["duration"].as_u64().filter(|seconds| *seconds > 0).map(|seconds| ((seconds + 30) / 60) as u32);
        Some(Entry {
            kind: kind.to_string(),
            page: format!("{SITE}/{shelf}/{slug}"),
            title,
            site: site_name,
            network,
            date: text(data, "date").chars().take(10).collect(),
            performers,
            tags,
            description,
            minutes,
            studio_page: address(data, "url"),
            poster,
            background: background.filter(|background| address(data, "poster").as_deref() != Some(background.as_str())),
            born,
            faces,
        })
    }

    /// A performer the catalog's birthday makes younger than 18 on the entry's release date, said as a hint.
    pub fn too_young(&self) -> Option<String> {
        let (year, month, day) = super::record::parse_date(&self.date)?;
        self.born.iter().find_map(|(name, birthday)| {
            let (born_year, born_month, born_day) = super::record::parse_date(birthday)?;
            let age = year - born_year - i32::from((month, day) < (born_month, born_day));
            (age < 18).then(|| format!("{NAME} gives {name}'s birthday as {birthday}, so {age} when it was released on {}", self.date))
        })
    }

    /// Whether `path` (a file's name with its folders) names the entry: its title, site, network or one of its
    /// performers. A searched entry identifies a file only then, since a date alone matches hundreds of scenes.
    pub fn named_in(&self, path: &str) -> bool {
        let path = fold(path);
        [&self.title, &self.site, &self.network].into_iter().chain(self.performers.iter()).map(|name| fold(name)).any(|name| name.len() >= 4 && path.contains(&name))
    }

    /// The entry's words, for the checks that read what research saw.
    pub fn words(&self) -> String {
        [self.title.as_str(), &self.site, &self.network, &self.performers.join(", "), &self.tags.join(", "), &self.description]
            .into_iter()
            .filter(|part| !part.is_empty())
            .collect::<Vec<_>>()
            .join(". ")
    }

    /// The images the entry offers as artwork.
    pub fn images(&self) -> Vec<String> {
        self.poster.iter().chain(self.background.iter()).cloned().collect()
    }
}

/// What a catalog search asks for: a release name for the catalog to read, or the fields research knows.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Query {
    pub shelf: Option<Shelf>,
    pub parse: String,
    pub title: String,
    pub site: String,
    pub performer: String,
    pub date: String,
    pub year: Option<i32>,
}

impl Query {
    /// The query the model's call asks for.
    pub fn from_call(arguments: &Value) -> Query {
        let field = |key: &str| arguments[key].as_str().map(str::trim).unwrap_or("").to_string();
        Query {
            shelf: arguments["kind"].as_str().map(Shelf::parse),
            parse: field("parse"),
            title: field("title"),
            site: field("site"),
            performer: field("performer"),
            date: field("date"),
            year: arguments["year"].as_i64().and_then(|year| i32::try_from(year).ok()).filter(|year| (1950..=2100).contains(year)),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.names_nothing() && self.date.is_empty() && self.year.is_none()
    }

    /// Whether the query gives no name, title, site or performer, which leaves at most a date to match hundreds of
    /// scenes by.
    fn names_nothing(&self) -> bool {
        self.parse.is_empty() && self.title.is_empty() && self.site.is_empty() && self.performer.is_empty()
    }

    /// The query in one line, for the owner watching research and for telling a repeat apart.
    pub fn shown(&self) -> String {
        let mut parts = Vec::new();
        if self.shelf == Some(Shelf::Movies) {
            parts.push("movies:".to_string());
        }
        for part in [&self.parse, &self.site, &self.title, &self.performer, &self.date] {
            if !part.is_empty() {
                parts.push(part.clone());
            }
        }
        if let Some(year) = self.year {
            parts.push(year.to_string());
        }
        parts.join(" ")
    }

    /// The query string the catalog's search reads, but for the site, which is asked by its number once known. A
    /// performer is searched by name, since the catalog's performer filter takes only its own numbers.
    fn pairs(&self) -> Vec<(&'static str, String)> {
        let mut pairs = Vec::new();
        if !self.parse.is_empty() {
            pairs.push(("parse", self.parse.clone()));
        }
        if !self.title.is_empty() {
            pairs.push(("title", self.title.clone()));
        }
        if !self.performer.is_empty() {
            pairs.push(("q", self.performer.clone()));
        }
        if !self.date.is_empty() {
            pairs.push(("date", self.date.clone()));
        }
        if let Some(year) = self.year {
            pairs.push(("year", year.to_string()));
        }
        pairs.push(("per_page", ENTRIES.to_string()));
        pairs
    }
}

/// What a catalog search found, with a word for the model when the catalog could not be asked as it was.
#[derive(Debug, Default)]
pub struct Searched {
    pub entries: Vec<Entry>,
    pub note: Option<String>,
}

impl Searched {
    fn note(note: String) -> Searched {
        Searched { entries: Vec::new(), note: Some(note) }
    }
}

/// A site the catalog knows, by its number, or the names of the sites it has that are spelled like it.
type SiteAnswer = Result<i64, Vec<String>>;

/// The catalog, asked with the owner's API key.
#[derive(Clone)]
pub struct Catalog {
    key: String,
    api: String,
    http: reqwest::Client,
    last: std::sync::Arc<tokio::sync::Mutex<Option<std::time::Instant>>>,
    /// Set once the catalog turns the key away, so the service can tell the owner.
    refused: std::sync::Arc<std::sync::atomic::AtomicBool>,
    /// Sites already looked up, by their folded name.
    sites: std::sync::Arc<std::sync::Mutex<std::collections::HashMap<String, SiteAnswer>>>,
    /// What each fingerprint already asked matched, so a file looked up before its research is not asked twice.
    fingerprints: std::sync::Arc<std::sync::Mutex<std::collections::HashMap<String, Vec<Entry>>>>,
}

impl Catalog {
    pub fn new(key: &str) -> Catalog {
        Catalog::at(API, key)
    }

    /// The catalog at another address, for tests.
    pub fn at(api: &str, key: &str) -> Catalog {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(25))
            .connect_timeout(Duration::from_secs(8))
            .user_agent(concat!("crucible-server/", env!("CARGO_PKG_VERSION")))
            .build()
            .expect("an HTTP client builds");
        Catalog {
            key: key.trim().to_string(),
            api: api.trim_end_matches('/').to_string(),
            http,
            last: Default::default(),
            refused: Default::default(),
            sites: Default::default(),
            fingerprints: Default::default(),
        }
    }

    /// Whether the catalog has turned the key away since this catalog was made.
    pub fn refused(&self) -> bool {
        self.refused.load(std::sync::atomic::Ordering::Relaxed)
    }

    /// Asks the catalog for `path`, a moment after the last request at the earliest, waiting out a short "try again
    /// after" once. A missing entry is `None`.
    async fn get(&self, path: &str, query: &[(&str, String)]) -> Result<Option<Value>, CatalogError> {
        for attempt in 0..2 {
            {
                let mut last = self.last.lock().await;
                if let Some(at) = *last {
                    let since = at.elapsed();
                    if since < SPACING {
                        tokio::time::sleep(SPACING - since).await;
                    }
                }
                *last = Some(std::time::Instant::now());
            }
            let response = self
                .http
                .get(format!("{}/{path}", self.api))
                .query(query)
                .bearer_auth(&self.key)
                .header("Accept", "application/json")
                .send()
                .await
                .map_err(|error| CatalogError::Unreachable(error.without_url().to_string()))?;
            let status = response.status().as_u16();
            match status {
                200..=299 => return response.json::<Value>().await.map(Some).map_err(|_| CatalogError::Shape),
                404 => return Ok(None),
                401 | 403 => {
                    self.refused.store(true, std::sync::atomic::Ordering::Relaxed);
                    return Err(CatalogError::Refused);
                }
                429 => {
                    let wait =
                        response.headers().get(reqwest::header::RETRY_AFTER).and_then(|wait| wait.to_str().ok()?.trim().parse::<u64>().ok()).unwrap_or(30);
                    if attempt == 0 && wait <= LONGEST_WAIT {
                        tokio::time::sleep(Duration::from_secs(wait.max(1))).await;
                        continue;
                    }
                    return Err(CatalogError::Busy);
                }
                _ => return Err(CatalogError::Status(status)),
            }
        }
        Err(CatalogError::Busy)
    }

    /// The account the key belongs to, by name, which also shows the key works.
    pub async fn account(&self) -> Result<String, CatalogError> {
        let user = self.get("auth/user", &[]).await?.ok_or(CatalogError::Refused)?;
        let user = user.get("data").filter(|data| data.is_object()).unwrap_or(&user);
        Ok(Some(text(user, "name")).filter(|name| !name.is_empty()).unwrap_or_else(|| "your account".into()))
    }

    /// The scenes whose files have this fingerprint, or the movies when no scene has it.
    pub async fn by_fingerprint(&self, oshash: &str) -> Result<Vec<Entry>, CatalogError> {
        if let Some(known) = self.fingerprints.lock().unwrap_or_else(std::sync::PoisonError::into_inner).get(oshash) {
            return Ok(known.clone());
        }
        let found = self.ask_fingerprint(oshash).await?;
        self.fingerprints.lock().unwrap_or_else(std::sync::PoisonError::into_inner).insert(oshash.to_string(), found.clone());
        Ok(found)
    }

    /// Whether the catalog knows the file at `path` by its fingerprint. A file this machine cannot read (a server in a
    /// container that does not see Plex's folders), or a catalog that cannot answer now, counts as unknown.
    pub async fn knows_file(&self, path: &str) -> bool {
        let file = std::path::PathBuf::from(path);
        let Ok(Ok(oshash)) = tokio::task::spawn_blocking(move || oshash(&file)).await else { return false };
        self.by_fingerprint(&oshash).await.is_ok_and(|found| !found.is_empty())
    }

    /// The performers the catalog finds for a name, whatever they are called.
    pub async fn performers(&self, name: &str) -> Result<Vec<Performer>, CatalogError> {
        let answer = self.get("performers", &[("q", name.trim().to_string()), ("per_page", PERFORMERS.to_string())]).await?;
        Ok(answer.as_ref().and_then(|answer| answer["data"].as_array()).map(|list| list.iter().map(Performer::read).collect()).unwrap_or_default())
    }

    /// The scene or movie at `path`, such as `scenes/office-hours`.
    pub async fn entry(&self, path: &str) -> Result<Option<Entry>, CatalogError> {
        Ok(self.get(path, &[]).await?.and_then(|answer| Entry::read(&answer["data"])))
    }

    async fn ask_fingerprint(&self, oshash: &str) -> Result<Vec<Entry>, CatalogError> {
        for shelf in [Shelf::Scenes, Shelf::Movies] {
            let answer = self.get(&format!("{}/hash/{oshash}", shelf.path()), &[("type", "OSHASH".to_string())]).await?;
            let Some(answer) = answer else { continue };
            let found: Vec<Entry> = match &answer["data"] {
                Value::Array(list) => list.iter().filter_map(Entry::read).collect(),
                data @ Value::Object(_) => Entry::read(data).into_iter().collect(),
                _ => Vec::new(),
            };
            if !found.is_empty() {
                return Ok(found);
            }
        }
        Ok(Vec::new())
    }

    /// The number of the site the catalog calls `name`, or the names of its sites spelled like it. The catalog's own
    /// site filter ignores a name it does not know and answers with every site's scenes, so a site is always asked by
    /// its number.
    async fn site(&self, name: &str) -> Result<SiteAnswer, CatalogError> {
        let wanted = fold(name);
        if let Some(known) = self.sites.lock().unwrap_or_else(std::sync::PoisonError::into_inner).get(&wanted) {
            return Ok(known.clone());
        }
        let answer = self.get("sites", &[("q", name.trim().to_string()), ("per_page", "10".to_string())]).await?;
        let listed = answer.as_ref().and_then(|answer| answer["data"].as_array()).cloned().unwrap_or_default();
        let found = listed
            .iter()
            .find(|site| fold(&text(site, "name")) == wanted || fold(&text(site, "short_name")) == wanted)
            .and_then(|site| site["id"].as_i64())
            .ok_or_else(|| listed.iter().map(|site| text(site, "name")).filter(|name| !name.is_empty()).take(5).collect());
        self.sites.lock().unwrap_or_else(std::sync::PoisonError::into_inner).insert(wanted, found.clone());
        Ok(found)
    }

    /// Searches the catalog's scenes, or its movies when the query says so. A query that names nothing but a date,
    /// or a site the catalog does not have, is answered with a note instead, since the catalog would answer it with
    /// scenes that only share the day.
    pub async fn search(&self, query: &Query) -> Result<Searched, CatalogError> {
        if query.names_nothing() {
            return Ok(Searched::note(
                "A date alone matches hundreds of scenes: search with the site or a performer as well, or give parse the file name.".into(),
            ));
        }
        let mut pairs = query.pairs();
        if !query.site.is_empty() {
            match self.site(&query.site).await? {
                Ok(id) => pairs.extend([("site_id", id.to_string()), ("site_operation", "Site/Parent/Network".to_string())]),
                Err(alike) if alike.is_empty() => {
                    return Ok(Searched::note(format!("{NAME} has no site called {}, so it does not list this site's scenes: search the web for them.", query.site)))
                }
                Err(alike) => {
                    return Ok(Searched::note(format!(
                        "{NAME} has no site called {}. Sites with similar names: {}. Search again with one of these only if it is the same site; otherwise search the web.",
                        query.site,
                        alike.join(", ")
                    )))
                }
            }
        }
        let shelf = query.shelf.unwrap_or(Shelf::Scenes);
        let answer = self.get(shelf.path(), &pairs).await?;
        let entries = answer.and_then(|answer| answer["data"].as_array().map(|list| list.iter().filter_map(Entry::read).take(ENTRIES).collect())).unwrap_or_default();
        Ok(Searched { entries, note: None })
    }
}

/// The fingerprint Stash and the catalog know a file by (the OpenSubtitles hash, "oshash"): the file's size plus every
/// 64-bit little-endian word of its first and last 64 KiB, as 16 hex digits. A file shorter than that counts as its
/// own first and last part.
pub fn oshash(path: &Path) -> std::io::Result<String> {
    let mut file = std::fs::File::open(path)?;
    let size = file.metadata()?.len();
    if size == 0 {
        return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, "the file is empty"));
    }
    let chunk = FINGERPRINT_CHUNK.min(size);
    let mut head = vec![0u8; chunk as usize];
    file.read_exact(&mut head)?;
    let mut tail = vec![0u8; chunk as usize];
    file.seek(SeekFrom::Start(size - chunk))?;
    file.read_exact(&mut tail)?;
    let mut sum = size;
    let joined: Vec<u8> = head.into_iter().chain(tail).collect();
    for word in joined.chunks_exact(8) {
        sum = sum.wrapping_add(u64::from_le_bytes(word.try_into().expect("eight bytes")));
    }
    Ok(format!("{sum:016x}"))
}

/// The catalog search tool, for research of adult files.
pub fn search_tool() -> Value {
    tool(
        "catalog_search",
        "Search ThePornDB, a catalog of adult scenes and movies with each one's title, site, network, release date, performers, description and artwork. Give parse a release or file name for the catalog to read, or fill the fields you know (site with date, or performer with title). Returns up to eight entries, each with its page address.",
        json!({"type": "object", "properties": {
            "kind": {"type": "string", "enum": ["scene", "movie"], "description": "Scenes unless the file holds a whole movie"},
            "parse": {"type": "string", "description": "A release or file name, such as \"Brazzers.24.05.17.Jane.Doe.Office.Hours\""},
            "site": {"type": "string", "description": "The site or studio, spelled out, such as \"Big Tits At Work\""},
            "title": {"type": "string"},
            "performer": {"type": "string"},
            "date": {"type": "string", "description": "YYYY-MM-DD"},
            "year": {"type": "integer"}}}),
    )
}

/// A catalog search's entries as the model reads them.
pub fn entries_for_model(searched: &Searched) -> Value {
    if let Some(note) = &searched.note {
        return json!({"entries": [], "note": note});
    }
    if searched.entries.is_empty() {
        return json!({"entries": [], "note": "ThePornDB has nothing for that. Try other fields (the site spelled out with the date, a performer with words of the title, or kind movie), or search the web."});
    }
    json!({"entries": searched.entries, "note": "An entry identifies the file only when its site, network, title or performers also appear in the file's name or folders; a date that agrees is not enough."})
}

#[cfg(test)]
pub(crate) mod tests {
    use std::sync::{Arc, Mutex};

    use axum::extract::{Path as UrlPath, Query as UrlQuery};
    use axum::http::{HeaderMap, StatusCode};
    use axum::routing::get;

    use super::*;

    fn scene() -> Value {
        json!({
            "id": "c0ffee", "_id": 42, "type": "Scene", "slug": "brazzers-office-hours", "title": "Office Hours",
            "description": "Jane   stays\nlate at the office.", "date": "2024-05-17", "duration": 1830,
            "url": "https://www.brazzers.com/video/1/office-hours", "poster": "https://cdn.theporndb.net/poster.jpg",
            "background": {"large": "https://cdn.theporndb.net/bg.jpg", "full": null},
            "site": {"name": "Big Tits At Work", "network": {"name": "Brazzers"}, "parent": {"name": "Brazzers"}},
            "performers": [
                {"name": "Jane D", "parent": {"name": "Jane Doe", "face": "https://cdn.theporndb.net/jane.jpg", "extras": {"birthday": "1990-02-03"}}},
                {"name": "Jane Doe"},
                {"name": "John Smith", "parent": null, "extra": {"birthday": null}}
            ],
            "tags": [{"name": "Office"}, {"name": ""}]
        })
    }

    #[test]
    fn reads_an_entry_as_research_uses_it() {
        let entry = Entry::read(&scene()).unwrap();
        assert_eq!(entry.page, "https://theporndb.net/scenes/brazzers-office-hours");
        assert_eq!((entry.site.as_str(), entry.network.as_str()), ("Big Tits At Work", "Brazzers"));
        assert_eq!(entry.performers, vec!["Jane Doe", "John Smith"]);
        assert_eq!(entry.born, vec![("Jane Doe".to_string(), "1990-02-03".to_string())]);
        assert_eq!(entry.tags, vec!["Office"]);
        assert_eq!(entry.description, "Jane stays late at the office.");
        assert_eq!(entry.minutes, Some(31));
        assert_eq!(entry.images(), vec!["https://cdn.theporndb.net/poster.jpg", "https://cdn.theporndb.net/bg.jpg"]);
        let movie = Entry::read(&json!({"id": 7, "type": "Movie", "title": "Anyone You Can Do", "site": {"name": "Wicked"}})).unwrap();
        assert_eq!((movie.page.as_str(), movie.kind.as_str()), ("https://theporndb.net/movies/7", "movie"));
        assert!(Entry::read(&json!({"slug": "x", "title": ""})).is_none());
        assert!(Entry::read(&json!({"title": "No way to open it"})).is_none());
    }

    #[test]
    fn a_query_from_the_model_keeps_only_what_it_gave() {
        let query = Query::from_call(&json!({"kind": "movie", "site": " Wicked ", "performer": "Jane Doe", "year": 2009, "date": ""}));
        assert_eq!(query.shelf, Some(Shelf::Movies));
        assert_eq!(query.shown(), "movies: Wicked Jane Doe 2009");
        assert_eq!(query.pairs(), vec![("q", "Jane Doe".to_string()), ("year", "2009".to_string()), ("per_page", "8".to_string())]);
        assert!(Query::from_call(&json!({"year": 12})).is_empty());
        assert!(Query::from_call(&json!({"date": "2001-09-27"})).names_nothing());
    }

    #[test]
    fn tells_a_performer_under_18_on_the_release_date_by_birthday() {
        let mut entry = Entry::read(&scene()).unwrap();
        assert_eq!(entry.too_young(), None);
        entry.born.push(("Kim Roe".into(), "2006-05-18".into()));
        assert_eq!(entry.too_young().as_deref(), Some("ThePornDB gives Kim Roe's birthday as 2006-05-18, so 17 when it was released on 2024-05-17"));
        entry.born[1].1 = "2006-05-17".into();
        assert_eq!(entry.too_young(), None);
        entry.date = String::new();
        entry.born[1].1 = "2020-01-01".into();
        assert_eq!(entry.too_young(), None);
    }

    #[test]
    fn a_searched_entry_counts_only_when_the_path_names_it() {
        let entry = Entry::read(&scene()).unwrap();
        assert!(entry.named_in("/media/Holy Grail/Jane Doe/btaw.24.05.17.mp4"));
        assert!(entry.named_in("/media/Holy Grail/BigTitsAtWork/24.05.17.mp4"));
        assert!(entry.named_in("/media/Holy Grail/Brazzers/office-hours.mp4"));
        assert!(!entry.named_in("/media/Holy Grail/ideepthroat.com - Heather Harmon Full Collection/2001/9-27-01.mp4"));
        assert_eq!(fold("iDeepThroat.com"), fold("I Deep Throat"));
    }

    #[test]
    fn fingerprints_files_as_stash_does() {
        let folder = tempfile::tempdir().unwrap();
        let big = folder.path().join("big.mp4");
        std::fs::write(&big, (0..300_000u32).map(|i| ((i * 31 + 7) % 251) as u8).collect::<Vec<_>>()).unwrap();
        assert_eq!(oshash(&big).unwrap(), "6be055c538b1ae32");
        let small = folder.path().join("small.mp4");
        std::fs::write(&small, (0..1000u32).map(|i| ((i * 13 + 5) % 256) as u8).collect::<Vec<_>>()).unwrap();
        assert_eq!(oshash(&small).unwrap(), "1c6db70657a0f5aa");
        let empty = folder.path().join("empty.mp4");
        std::fs::write(&empty, b"").unwrap();
        assert!(oshash(&empty).is_err());
    }

    /// A scene of a performer the catalog says was 17 on its release day.
    pub(crate) fn young_scene() -> Value {
        let mut young = scene();
        young["slug"] = json!("brazzers-office-hours-2");
        young["performers"][2] = json!({"name": "Kim Roe", "parent": {"name": "Kim Roe", "extras": {"birthday": "2006-05-18"}}});
        young
    }

    /// A catalog that knows one scene by its fingerprint and answers searches with it, recording what it was asked:
    /// it has the site Big Tits At Work (106) and one named like Nowhere, and it answers a parsed name with the scene
    /// whatever the name, as the real catalog answers with scenes that only share a date.
    pub(crate) async fn catalog(key: &'static str) -> (String, Arc<Mutex<Vec<String>>>) {
        let asked = Arc::new(Mutex::new(Vec::new()));
        let (by_hash, by_search, user, sites) = (asked.clone(), asked.clone(), asked.clone(), asked.clone());
        let allowed = move |headers: &HeaderMap| headers.get("authorization").and_then(|value| value.to_str().ok()) == Some(&format!("Bearer {key}"));
        let router = axum::Router::new()
            .route(
                "/{shelf}/hash/{hash}",
                get(move |UrlPath((shelf, hash)): UrlPath<(String, String)>, headers: HeaderMap| {
                    let asked = by_hash.clone();
                    async move {
                        asked.lock().unwrap().push(format!("hash {shelf} {hash}"));
                        if !allowed(&headers) {
                            return (StatusCode::UNAUTHORIZED, axum::Json(json!({"message": "Unauthenticated."})));
                        }
                        if shelf == "scenes" && hash == "6be055c538b1ae32" {
                            (StatusCode::OK, axum::Json(json!({"data": scene()})))
                        } else if shelf == "scenes" && hash == "1c6db70657a0f5aa" {
                            (StatusCode::OK, axum::Json(json!({"data": [young_scene()]})))
                        } else {
                            (StatusCode::NOT_FOUND, axum::Json(json!({"message": "Not found"})))
                        }
                    }
                }),
            )
            .route(
                "/scenes",
                get(move |UrlQuery(query): UrlQuery<Vec<(String, String)>>| {
                    let asked = by_search.clone();
                    async move {
                        let shown = query.iter().map(|(key, value)| format!("{key}={value}")).collect::<Vec<_>>().join("&");
                        asked.lock().unwrap().push(format!("search {shown}"));
                        let hit = query.iter().any(|(key, value)| (key == "site_id" && value == "106") || (key == "q" && value == "Jane Doe") || key == "parse");
                        axum::Json(json!({"data": if hit { vec![scene()] } else { Vec::new() }, "meta": {"total": usize::from(hit)}}))
                    }
                }),
            )
            .route(
                "/scenes/{slug}",
                get(|UrlPath(slug): UrlPath<String>| async move {
                    if slug == "brazzers-office-hours" {
                        (StatusCode::OK, axum::Json(json!({"data": scene()})))
                    } else {
                        (StatusCode::NOT_FOUND, axum::Json(json!({"message": "Not found"})))
                    }
                }),
            )
            .route(
                "/performers",
                get(|UrlQuery(query): UrlQuery<Vec<(String, String)>>| async move {
                    let wanted = query.iter().find(|(key, _)| key == "q").map(|(_, value)| value.clone()).unwrap_or_default();
                    axum::Json(match wanted.as_str() {
                        "Solo Star" => json!({"data": [{"name": "Solo Star", "face": "https://cdn.theporndb.net/solo.jpg"}, {"name": "Solo Starr"}]}),
                        "Jane Doe" => json!({"data": [{"name": "Jane Doe", "face": "https://cdn.theporndb.net/one.jpg"}, {"name": "Jane Doe", "face": "https://cdn.theporndb.net/two.jpg"}]}),
                        _ => json!({"data": []}),
                    })
                }),
            )
            .route(
                "/sites",
                get(move |UrlQuery(query): UrlQuery<Vec<(String, String)>>| {
                    let asked = sites.clone();
                    async move {
                        let wanted = query.iter().find(|(key, _)| key == "q").map(|(_, value)| value.clone()).unwrap_or_default();
                        asked.lock().unwrap().push(format!("sites {wanted}"));
                        let data = match fold(&wanted).as_str() {
                            "bigtitsatwork" | "btaw" => json!([{"id": 106, "name": "Big Tits At Work", "short_name": "bigtitsatwork"}]),
                            "nowhere" => json!([{"id": 5, "name": "Nowhere Studios Plus", "short_name": "nowherestudiosplus"}]),
                            _ => json!([]),
                        };
                        axum::Json(json!({"data": data}))
                    }
                }),
            )
            .route(
                "/auth/user",
                get(move |headers: HeaderMap| {
                    let asked = user.clone();
                    async move {
                        asked.lock().unwrap().push("user".into());
                        if allowed(&headers) {
                            (StatusCode::OK, axum::Json(json!({"data": {"id": 1, "name": "owner"}})))
                        } else {
                            (StatusCode::UNAUTHORIZED, axum::Json(json!({"message": "Unauthenticated."})))
                        }
                    }
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        (url, asked)
    }

    #[tokio::test]
    async fn finds_by_fingerprint_and_search_and_tells_a_refused_key() {
        let (url, asked) = catalog("good").await;
        let good = Catalog::at(&url, "good");
        assert_eq!(good.account().await.unwrap(), "owner");
        let found = good.by_fingerprint("6be055c538b1ae32").await.unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].title, "Office Hours");
        assert!(!asked.lock().unwrap().iter().any(|line| line == "hash movies 6be055c538b1ae32"));
        assert_eq!(good.by_fingerprint("6be055c538b1ae32").await.unwrap(), found);
        assert_eq!(asked.lock().unwrap().iter().filter(|line| line.starts_with("hash ")).count(), 1);
        let folder = tempfile::tempdir().unwrap();
        let file = folder.path().join("known.mp4");
        std::fs::write(&file, (0..300_000u32).map(|i| ((i * 31 + 7) % 251) as u8).collect::<Vec<_>>()).unwrap();
        assert!(good.knows_file(&file.to_string_lossy()).await);
        assert!(!good.knows_file("/nowhere/unreadable.mp4").await);
        assert!(good.by_fingerprint("0000000000000000").await.unwrap().is_empty());
        assert!(asked.lock().unwrap().iter().any(|line| line == "hash movies 0000000000000000"));
        let query = Query { site: "Big Tits At Work".into(), date: "2024-05-17".into(), ..Query::default() };
        assert_eq!(good.search(&query).await.unwrap().entries.len(), 1);
        assert_eq!(good.search(&Query { site: "bigtitsatwork".into(), ..Query::default() }).await.unwrap().entries.len(), 1);
        assert!(asked.lock().unwrap().contains(&"search date=2024-05-17&per_page=8&site_id=106&site_operation=Site/Parent/Network".to_string()));
        assert_eq!(asked.lock().unwrap().iter().filter(|line| line.starts_with("sites ")).count(), 1);
        assert_eq!(good.search(&Query { performer: "Jane Doe".into(), year: Some(2024), ..Query::default() }).await.unwrap().entries.len(), 1);
        let searches = asked.lock().unwrap().iter().filter(|line| line.starts_with("search ")).count();
        let unknown = good.search(&Query { site: "iDeepThroat".into(), date: "2001-09-27".into(), ..Query::default() }).await.unwrap();
        assert!(unknown.entries.is_empty() && unknown.note.as_deref().unwrap().contains("has no site called iDeepThroat"));
        let alike = good.search(&Query { site: "Nowhere".into(), ..Query::default() }).await.unwrap();
        assert!(alike.note.as_deref().unwrap().contains("Sites with similar names: Nowhere Studios Plus."));
        let dated = good.search(&Query { date: "2001-09-27".into(), year: Some(2001), ..Query::default() }).await.unwrap();
        assert!(dated.entries.is_empty() && dated.note.as_deref().unwrap().starts_with("A date alone"));
        assert_eq!(asked.lock().unwrap().iter().filter(|line| line.starts_with("search ")).count(), searches);
        let bad = Catalog::at(&url, "bad");
        assert!(matches!(bad.account().await, Err(CatalogError::Refused)));
        assert!(matches!(bad.by_fingerprint("6be055c538b1ae32").await, Err(CatalogError::Refused)));
        assert!(bad.refused() && !good.refused());
    }
}
