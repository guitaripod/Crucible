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
        for performer in data["performers"].as_array().into_iter().flatten() {
            let name = Some(text(&performer["parent"], "name")).filter(|name| !name.is_empty()).unwrap_or_else(|| text(performer, "name"));
            if !name.is_empty() && !performers.iter().any(|known| known.eq_ignore_ascii_case(&name)) {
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
        })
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
        self.parse.is_empty() && self.title.is_empty() && self.site.is_empty() && self.performer.is_empty() && self.date.is_empty() && self.year.is_none()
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

    /// The query string the catalog's search reads.
    fn pairs(&self) -> Vec<(&'static str, String)> {
        let mut pairs = Vec::new();
        if !self.parse.is_empty() {
            pairs.push(("parse", self.parse.clone()));
        }
        if !self.title.is_empty() {
            pairs.push(("title", self.title.clone()));
        }
        if !self.site.is_empty() {
            pairs.push(("site", self.site.clone()));
        }
        if !self.performer.is_empty() {
            pairs.push(("performers", self.performer.clone()));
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

/// The catalog, asked with the owner's API key.
#[derive(Clone)]
pub struct Catalog {
    key: String,
    api: String,
    http: reqwest::Client,
    last: std::sync::Arc<tokio::sync::Mutex<Option<std::time::Instant>>>,
    /// Set once the catalog turns the key away, so the service can tell the owner.
    refused: std::sync::Arc<std::sync::atomic::AtomicBool>,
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
        Catalog { key: key.trim().to_string(), api: api.trim_end_matches('/').to_string(), http, last: Default::default(), refused: Default::default() }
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

    /// The scenes and movies whose files have this fingerprint.
    pub async fn by_fingerprint(&self, oshash: &str) -> Result<Vec<Entry>, CatalogError> {
        let mut found = Vec::new();
        for shelf in [Shelf::Scenes, Shelf::Movies] {
            let answer = self.get(&format!("{}/hash/{oshash}", shelf.path()), &[("type", "OSHASH".to_string())]).await?;
            let Some(answer) = answer else { continue };
            match &answer["data"] {
                Value::Array(list) => found.extend(list.iter().filter_map(Entry::read)),
                data @ Value::Object(_) => found.extend(Entry::read(data)),
                _ => {}
            }
        }
        Ok(found)
    }

    /// Searches the catalog's scenes, or its movies when the query says so.
    pub async fn search(&self, query: &Query) -> Result<Vec<Entry>, CatalogError> {
        let shelf = query.shelf.unwrap_or(Shelf::Scenes);
        let answer = self.get(shelf.path(), &query.pairs()).await?;
        Ok(answer.and_then(|answer| answer["data"].as_array().map(|list| list.iter().filter_map(Entry::read).take(ENTRIES).collect())).unwrap_or_default())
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
pub fn entries_for_model(entries: &[Entry]) -> Value {
    if entries.is_empty() {
        return json!({"entries": [], "note": "ThePornDB has nothing for that. Try other fields (the site spelled out with the date, a performer with words of the title, or kind movie), or search the web."});
    }
    json!({"entries": entries})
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
            "performers": [{"name": "Jane D", "parent": {"name": "Jane Doe"}}, {"name": "Jane Doe"}, {"name": "John Smith", "parent": null}],
            "tags": [{"name": "Office"}, {"name": ""}]
        })
    }

    #[test]
    fn reads_an_entry_as_research_uses_it() {
        let entry = Entry::read(&scene()).unwrap();
        assert_eq!(entry.page, "https://theporndb.net/scenes/brazzers-office-hours");
        assert_eq!((entry.site.as_str(), entry.network.as_str()), ("Big Tits At Work", "Brazzers"));
        assert_eq!(entry.performers, vec!["Jane Doe", "John Smith"]);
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
        let query = Query::from_call(&json!({"kind": "movie", "site": " Wicked ", "year": 2009, "date": ""}));
        assert_eq!(query.shelf, Some(Shelf::Movies));
        assert_eq!(query.shown(), "movies: Wicked 2009");
        assert_eq!(query.pairs(), vec![("site", "Wicked".to_string()), ("year", "2009".to_string()), ("per_page", "8".to_string())]);
        assert!(Query::from_call(&json!({"year": 12})).is_empty());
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

    /// A catalog that knows one scene by its fingerprint and answers searches with it, recording what it was asked.
    pub(crate) async fn catalog(key: &'static str) -> (String, Arc<Mutex<Vec<String>>>) {
        let asked = Arc::new(Mutex::new(Vec::new()));
        let (by_hash, by_search, user) = (asked.clone(), asked.clone(), asked.clone());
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
                        let hit = query.iter().any(|(key, value)| key == "site" && value == "Big Tits At Work");
                        axum::Json(json!({"data": if hit { vec![scene()] } else { Vec::new() }, "meta": {"total": usize::from(hit)}}))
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
        assert!(good.by_fingerprint("0000000000000000").await.unwrap().is_empty());
        let query = Query { site: "Big Tits At Work".into(), date: "2024-05-17".into(), ..Query::default() };
        assert_eq!(good.search(&query).await.unwrap().len(), 1);
        assert!(good.search(&Query { parse: "nothing".into(), ..Query::default() }).await.unwrap().is_empty());
        assert!(asked.lock().unwrap().iter().any(|line| line == "hash movies 0000000000000000"));
        let bad = Catalog::at(&url, "bad");
        assert!(matches!(bad.account().await, Err(CatalogError::Refused)));
        assert!(matches!(bad.by_fingerprint("6be055c538b1ae32").await, Err(CatalogError::Refused)));
        assert!(bad.refused() && !good.refused());
    }
}
