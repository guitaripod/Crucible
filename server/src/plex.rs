//! The Plex Media Server this companion serves, always asked as the person making the request, so restricted
//! profiles see only what Plex already lets them see.

use std::time::Duration;

use reqwest::StatusCode;
use serde::Deserialize;

use crate::segments::{Chapter, Marker};

pub const PRODUCT: &str = "Crucible Server";
/// Titles read from a library in one request when only their words are wanted.
const TITLES_A_PAGE: usize = 5000;
/// What Plex leaves out of a listing read only for its words.
const LEFT_OUT: &str = "Media,Image,UltraBlurColors,Guid,Director,Writer,Country,Genre,Rating,Field,Collection,Label";

/// What went wrong talking to Plex.
#[derive(Debug, thiserror::Error)]
pub enum PlexError {
    #[error("Plex at {0} did not answer: {1}")]
    Unreachable(String, String),
    #[error("Plex refused the token")]
    Unauthorized,
    #[error("Plex has no item {0}")]
    NotFound(String),
    #[error("Plex answered {0}")]
    Status(u16),
    #[error("Plex sent something unexpected: {0}")]
    Decode(String),
}

#[derive(Clone)]
pub struct Plex {
    base: String,
    http: reqwest::Client,
    client_id: String,
}

#[derive(Debug, Deserialize)]
struct Envelope<T> {
    #[serde(rename = "MediaContainer")]
    container: T,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct IdentityContainer {
    #[serde(default)]
    machine_identifier: String,
    #[serde(default)]
    version: String,
}

#[derive(Debug, Default, Deserialize)]
struct ArtworkContainer {
    #[serde(rename = "Metadata", default)]
    metadata: Vec<ArtworkChoice>,
}

/// One image Plex has for an item's poster or background.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct ArtworkChoice {
    /// What Plex selects the image by: `upload://posters/…` for an uploaded one, `media://…` for one Plex made.
    #[serde(rename = "ratingKey", default)]
    pub key: String,
    #[serde(default)]
    pub selected: bool,
}

#[derive(Debug, Default, Deserialize)]
struct MetadataContainer {
    #[serde(rename = "Metadata", default)]
    metadata: Vec<Item>,
}

/// One item as Plex describes it, with only what the companion reads.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    #[serde(default)]
    pub rating_key: String,
    #[serde(default, rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub grandparent_title: Option<String>,
    #[serde(default)]
    pub grandparent_rating_key: Option<String>,
    #[serde(default)]
    pub parent_index: Option<i64>,
    #[serde(default)]
    pub index: Option<i64>,
    #[serde(default)]
    pub summary: Option<String>,
    #[serde(default)]
    pub duration: Option<u64>,
    #[serde(rename = "Marker", default)]
    pub markers: Vec<PlexMarker>,
    #[serde(rename = "Chapter", default)]
    pub chapters: Vec<PlexChapter>,
    #[serde(rename = "Media", default)]
    pub media: Vec<Media>,
    #[serde(rename = "Role", default)]
    pub roles: Vec<Role>,
    #[serde(default)]
    pub added_at: Option<i64>,
    #[serde(default)]
    pub updated_at: Option<i64>,
    #[serde(default)]
    pub title_sort: Option<String>,
    #[serde(default)]
    pub originally_available_at: Option<String>,
    #[serde(default)]
    pub studio: Option<String>,
    #[serde(default)]
    pub tagline: Option<String>,
    #[serde(default)]
    pub thumb: Option<String>,
    #[serde(default)]
    pub art: Option<String>,
    #[serde(default)]
    pub year: Option<i64>,
    #[serde(rename = "Field", default)]
    pub locks: Vec<FieldLock>,
    #[serde(rename = "Collection", default)]
    pub collections: Vec<Tag>,
    #[serde(rename = "Genre", default)]
    pub genres: Vec<Tag>,
}

/// A field the owner or a tool locked against Plex's own agents.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct FieldLock {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub locked: bool,
}

/// A tag such as a genre or a collection.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct Tag {
    #[serde(default)]
    pub tag: String,
}

/// A library on the server.
#[derive(Clone, Debug, Default, Deserialize)]
pub struct Section {
    #[serde(default)]
    pub key: String,
    #[serde(default)]
    pub title: String,
    #[serde(default, rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub agent: String,
}

#[derive(Debug, Default, Deserialize)]
struct SectionsContainer {
    #[serde(rename = "Directory", default)]
    directories: Vec<Section>,
}

/// A person in a library's cast, as Plex lists them for filtering.
#[derive(Clone, Debug, Default, PartialEq, Eq, Deserialize)]
pub struct Person {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub thumb: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
struct PeopleContainer {
    #[serde(rename = "Directory", default)]
    people: Vec<Person>,
}

impl Section {
    /// An "Other Videos" library: movies kept by Plex's Personal Media agent, which names items after their files.
    pub fn is_other_videos(&self) -> bool {
        self.kind == "movie" && matches!(self.agent.as_str(), "tv.plex.agents.none" | "com.plexapp.agents.none")
    }
}

#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlexMarker {
    #[serde(default, rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub start_time_offset: u64,
    #[serde(default)]
    pub end_time_offset: u64,
}

#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlexChapter {
    #[serde(default)]
    pub tag: Option<String>,
    #[serde(default)]
    pub start_time_offset: u64,
    #[serde(default)]
    pub end_time_offset: u64,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct Media {
    #[serde(rename = "Part", default)]
    pub parts: Vec<Part>,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct Part {
    #[serde(default)]
    pub id: u64,
    #[serde(default)]
    pub size: Option<u64>,
    #[serde(default)]
    pub key: Option<String>,
    #[serde(default)]
    pub file: Option<String>,
    #[serde(rename = "Stream", default)]
    pub streams: Vec<Stream>,
}

#[derive(Clone, Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Stream {
    #[serde(default)]
    pub id: u64,
    #[serde(default)]
    pub stream_type: u8,
    #[serde(default)]
    pub index: Option<u64>,
    #[serde(default)]
    pub codec: Option<String>,
    #[serde(default)]
    pub language_code: Option<String>,
    #[serde(default)]
    pub key: Option<String>,
    #[serde(default)]
    pub forced: Option<bool>,
    /// How a picture's brightness is coded: `smpte2084` for HDR10, `arib-std-b67` for HLG.
    #[serde(default)]
    pub color_trc: Option<String>,
    #[serde(default, rename = "DOVIProfile")]
    pub dovi_profile: Option<u8>,
    #[serde(default)]
    pub title: Option<String>,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct Role {
    #[serde(default)]
    pub tag: String,
    #[serde(default)]
    pub role: Option<String>,
}

impl Item {
    pub fn plex_markers(&self) -> Vec<Marker> {
        self.markers.iter().map(|marker| Marker { kind: marker.kind.clone(), start_ms: marker.start_time_offset, end_ms: marker.end_time_offset }).collect()
    }

    pub fn plex_chapters(&self) -> Vec<Chapter> {
        self.chapters
            .iter()
            .map(|chapter| Chapter { title: chapter.tag.clone().unwrap_or_default(), start_ms: chapter.start_time_offset, end_ms: chapter.end_time_offset })
            .collect()
    }

    /// The first file of the item, which is what plays.
    pub fn part(&self) -> Option<&Part> {
        self.media.first().and_then(|media| media.parts.first())
    }

    /// "S1 · E41", or the title when the item is not an episode.
    pub fn label(&self) -> String {
        match (self.parent_index, self.index) {
            (Some(season), Some(episode)) => format!("S{season} · E{episode}"),
            _ => self.title.clone(),
        }
    }
}

impl Stream {
    pub fn is_subtitle(&self) -> bool {
        self.stream_type == 3
    }

    /// Whether the subtitle is text the companion can read, rather than pictures of text.
    pub fn is_text(&self) -> bool {
        matches!(self.codec.as_deref().unwrap_or(""), "srt" | "subrip" | "ass" | "ssa" | "mov_text" | "webvtt" | "vtt" | "text" | "smi")
    }
}

impl Plex {
    pub fn new(base: &str, client_id: &str) -> Self {
        let http = reqwest::Client::builder().timeout(Duration::from_secs(30)).connect_timeout(Duration::from_secs(5)).build().expect("an HTTP client builds");
        Plex { base: base.trim_end_matches('/').to_string(), http, client_id: client_id.into() }
    }

    pub fn base(&self) -> &str {
        &self.base
    }

    fn request(&self, path: &str, token: Option<&str>) -> reqwest::RequestBuilder {
        self.request_with(reqwest::Method::GET, path, token)
    }

    fn request_with(&self, method: reqwest::Method, path: &str, token: Option<&str>) -> reqwest::RequestBuilder {
        let mut request = self
            .http
            .request(method, format!("{}{}", self.base, path))
            .header("Accept", "application/json")
            .header("X-Plex-Product", PRODUCT)
            .header("X-Plex-Client-Identifier", &self.client_id);
        if let Some(token) = token {
            request = request.header("X-Plex-Token", token);
        }
        request
    }

    async fn send(&self, path: &str, token: Option<&str>) -> Result<reqwest::Response, PlexError> {
        self.request(path, token).send().await.map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))
    }

    /// The server's machine identifier and version, which Plex gives without a token.
    pub async fn identity(&self) -> Result<(String, String), PlexError> {
        let response = self.send("/identity", None).await?;
        if !response.status().is_success() {
            return Err(PlexError::Status(response.status().as_u16()));
        }
        let body: Envelope<IdentityContainer> = response.json().await.map_err(|error| PlexError::Decode(error.to_string()))?;
        Ok((body.container.machine_identifier, body.container.version))
    }

    /// The negative control: Plex must refuse a request with no token and one with a made-up token, or anyone on the
    /// network could read the library through this companion.
    pub async fn refuses_strangers(&self) -> Result<bool, PlexError> {
        let anonymous = self.send("/library/sections", None).await?.status();
        let made_up = self.send("/library/sections", Some(&crate::pairing::new_device_token())).await?.status();
        Ok(anonymous == StatusCode::UNAUTHORIZED && made_up == StatusCode::UNAUTHORIZED)
    }

    /// Whether Plex accepts this token for this server.
    pub async fn accepts(&self, token: &str) -> Result<bool, PlexError> {
        let status = self.send("/library/sections", Some(token)).await?.status();
        match status {
            StatusCode::OK => Ok(true),
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => Ok(false),
            other => Err(PlexError::Status(other.as_u16())),
        }
    }

    async fn container(&self, path: &str, token: &str) -> Result<MetadataContainer, PlexError> {
        let response = self.send(path, Some(token)).await?;
        match response.status() {
            StatusCode::OK => {}
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => return Err(PlexError::Unauthorized),
            StatusCode::NOT_FOUND => return Err(PlexError::NotFound(path.into())),
            other => return Err(PlexError::Status(other.as_u16())),
        }
        let body: Envelope<MetadataContainer> = response.json().await.map_err(|error| PlexError::Decode(error.to_string()))?;
        Ok(body.container)
    }

    /// One item with its markers, chapters, files and streams, as the caller may see it.
    pub async fn item(&self, rating_key: &str, token: &str) -> Result<Item, PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let path = format!("/library/metadata/{key}?includeChapters=1&includeMarkers=1");
        self.container(&path, token).await?.metadata.into_iter().next().ok_or(PlexError::NotFound(key.into()))
    }

    /// Every episode of a show, in Plex's order.
    pub async fn episodes(&self, show_key: &str, token: &str) -> Result<Vec<Item>, PlexError> {
        let key = sanitize_key(show_key).ok_or_else(|| PlexError::NotFound(show_key.into()))?;
        Ok(self.container(&format!("/library/metadata/{key}/allLeaves"), token).await?.metadata)
    }

    /// The bytes behind a Plex path such as an external subtitle's `/library/streams/{id}`.
    pub async fn download(&self, path: &str, token: &str) -> Result<Vec<u8>, PlexError> {
        if !path.starts_with("/library/") {
            return Err(PlexError::NotFound(path.into()));
        }
        let response = self.send(path, Some(token)).await?;
        if !response.status().is_success() {
            return Err(PlexError::Status(response.status().as_u16()));
        }
        Ok(response.bytes().await.map_err(|error| PlexError::Decode(error.to_string()))?.to_vec())
    }

    /// The libraries this token may see.
    pub async fn sections(&self, token: &str) -> Result<Vec<Section>, PlexError> {
        let response = self.send("/library/sections", Some(token)).await?;
        match response.status() {
            StatusCode::OK => {}
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => return Err(PlexError::Unauthorized),
            other => return Err(PlexError::Status(other.as_u16())),
        }
        let body: Envelope<SectionsContainer> = response.json().await.map_err(|error| PlexError::Decode(error.to_string()))?;
        Ok(body.container.directories)
    }

    /// The films (`kind` 1), shows (2) or episodes (4) of a library this token may see, with their synopses and leading
    /// cast and without their files and artwork, a page at a time so a large library never arrives as one answer.
    pub async fn section_titles(&self, section: &str, kind: u8, token: &str) -> Result<Vec<Item>, PlexError> {
        let key = sanitize_key(section).ok_or_else(|| PlexError::NotFound(section.into()))?;
        let mut items = Vec::new();
        loop {
            let path = format!(
                "/library/sections/{key}/all?type={kind}&excludeElements={LEFT_OUT}&X-Plex-Container-Start={}&X-Plex-Container-Size={TITLES_A_PAGE}",
                items.len()
            );
            let page = self.container(&path, token).await?.metadata;
            let full = page.len() == TITLES_A_PAGE;
            items.extend(page);
            if !full {
                return Ok(items);
            }
        }
    }

    /// Every video in a movie-type library, with its files.
    pub async fn section_videos(&self, section: &str, token: &str) -> Result<Vec<Item>, PlexError> {
        let key = sanitize_key(section).ok_or_else(|| PlexError::NotFound(section.into()))?;
        Ok(self.container(&format!("/library/sections/{key}/all?type=1"), token).await?.metadata)
    }

    /// Everyone in the cast of a library's videos, with the picture Plex shows for them.
    pub async fn section_cast(&self, section: &str, token: &str) -> Result<Vec<Person>, PlexError> {
        let key = sanitize_key(section).ok_or_else(|| PlexError::NotFound(section.into()))?;
        let response = self.send(&format!("/library/sections/{key}/actor"), Some(token)).await?;
        Self::accepted(response.status())?;
        let body: Envelope<PeopleContainer> = response.json().await.map_err(|error| PlexError::Decode(error.to_string()))?;
        Ok(body.container.people)
    }

    /// Writes fields of one video in a movie-type library: `pairs` are Plex's own edit parameters, such as
    /// `title.value` and `title.locked`. Only the server's owner may edit.
    pub async fn edit(&self, section: &str, rating_key: &str, pairs: &[(String, String)], token: &str) -> Result<(), PlexError> {
        let section = sanitize_key(section).ok_or_else(|| PlexError::NotFound(section.into()))?;
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let mut query: Vec<(String, String)> = vec![("type".into(), "1".into()), ("id".into(), key.into())];
        query.extend(pairs.iter().cloned());
        let response = self
            .request_with(reqwest::Method::PUT, &format!("/library/sections/{section}/all?{}", edit_query(&query)), Some(token))
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    /// Uploads an image as an item's poster (`posters`) or background (`arts`); Plex keeps the bytes and selects it.
    /// Asks Plex to look at an item again with its own agent, which fills every unlocked field and picks the artwork.
    pub async fn refresh_item(&self, rating_key: &str, token: &str) -> Result<(), PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let response = self
            .request_with(reqwest::Method::PUT, &format!("/library/metadata/{key}/refresh"), Some(token))
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    /// Chooses a subtitle stream of a file for the person whose token this is, as Plex's own players do.
    pub async fn select_subtitle(&self, part_id: u64, stream_id: u64, token: &str) -> Result<(), PlexError> {
        let response = self
            .request_with(reqwest::Method::PUT, &format!("/library/parts/{part_id}?subtitleStreamID={stream_id}&allParts=1"), Some(token))
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    /// The images Plex has for an item's poster or background, with the one it shows marked.
    pub async fn artwork_choices(&self, rating_key: &str, kind: Artwork, token: &str) -> Result<Vec<ArtworkChoice>, PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let path = format!("/library/metadata/{key}/{}", kind.path());
        let response = self.send(&path, Some(token)).await?;
        match response.status() {
            StatusCode::OK => {}
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => return Err(PlexError::Unauthorized),
            StatusCode::NOT_FOUND => return Err(PlexError::NotFound(path)),
            other => return Err(PlexError::Status(other.as_u16())),
        }
        let body: Envelope<ArtworkContainer> = response.json().await.map_err(|error| PlexError::Decode(error.to_string()))?;
        Ok(body.container.metadata)
    }

    /// The key of the image Plex shows as an item's poster or background, when it shows one.
    pub async fn chosen_artwork(&self, rating_key: &str, kind: Artwork, token: &str) -> Result<Option<String>, PlexError> {
        Ok(self.artwork_choices(rating_key, kind, token).await?.into_iter().find(|choice| choice.selected).map(|choice| choice.key))
    }

    /// Shows one of the item's images, by the key `artwork_choices` gave, as its poster or background.
    pub async fn choose_artwork(&self, rating_key: &str, kind: Artwork, choice: &str, token: &str) -> Result<(), PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let response = self
            .request_with(reqwest::Method::PUT, &format!("/library/metadata/{key}/{}", kind.chosen_path()), Some(token))
            .query(&[("url", choice)])
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    /// Stops showing one of the item's images as its poster or background, so it shows none, as an item Plex has made
    /// no image for does.
    pub async fn clear_artwork(&self, rating_key: &str, kind: Artwork, choice: &str, token: &str) -> Result<(), PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let response = self
            .request_with(reqwest::Method::DELETE, &format!("/library/metadata/{key}/{}", kind.chosen_path()), Some(token))
            .query(&[("url", choice)])
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    pub async fn upload_artwork(&self, rating_key: &str, kind: Artwork, bytes: Vec<u8>, token: &str) -> Result<(), PlexError> {
        let key = sanitize_key(rating_key).ok_or_else(|| PlexError::NotFound(rating_key.into()))?;
        let response = self
            .request_with(reqwest::Method::POST, &format!("/library/metadata/{key}/{}", kind.path()), Some(token))
            .body(bytes)
            .send()
            .await
            .map_err(|error| PlexError::Unreachable(self.base.clone(), error.to_string()))?;
        Self::accepted(response.status())
    }

    fn accepted(status: StatusCode) -> Result<(), PlexError> {
        match status {
            status if status.is_success() => Ok(()),
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => Err(PlexError::Unauthorized),
            StatusCode::NOT_FOUND => Err(PlexError::NotFound("item".into())),
            other => Err(PlexError::Status(other.as_u16())),
        }
    }

    /// A streaming request for a file Plex serves, for a companion on another machine than the media.
    pub fn file_request(&self, part_key: &str, token: &str) -> Option<reqwest::RequestBuilder> {
        part_key.starts_with("/library/parts/").then(|| self.request(part_key, Some(token)).timeout(Duration::from_secs(3600)))
    }
}

/// Which of an item's two images an upload is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Artwork {
    Poster,
    Background,
}

impl Artwork {
    fn path(self) -> &'static str {
        match self {
            Artwork::Poster => "posters",
            Artwork::Background => "arts",
        }
    }

    /// The path that selects one of the item's images as this kind.
    fn chosen_path(self) -> &'static str {
        match self {
            Artwork::Poster => "poster",
            Artwork::Background => "art",
        }
    }

    /// The image in words.
    pub fn noun(self) -> &'static str {
        match self {
            Artwork::Poster => "poster",
            Artwork::Background => "background",
        }
    }

    /// The field that locks this image against Plex's own agents.
    pub fn lock_field(self) -> &'static str {
        match self {
            Artwork::Poster => "thumb.locked",
            Artwork::Background => "art.locked",
        }
    }
}

/// What separates the tags of one removal in an edit pair (`genre[].tag.tag-`): Plex reads the tags to remove as a
/// list split by literal commas, each tag encoded on its own, so a comma inside a tag stays part of it.
pub const TAG_LIST: char = '\u{1f}';

/// The query of an edit: every name and value percent-encoded, and a removal's tags each encoded and joined by a
/// literal comma, which is how Plex tells the tags of one removal apart.
fn edit_query(pairs: &[(String, String)]) -> String {
    pairs
        .iter()
        .map(|(name, value)| {
            let value = if name.ends_with(".tag.tag-") { value.split(TAG_LIST).map(encode).collect::<Vec<_>>().join(",") } else { encode(value) };
            format!("{}={value}", encode(name))
        })
        .collect::<Vec<_>>()
        .join("&")
}

/// Text percent-encoded for a query, every byte outside letters, digits and `-._~` escaped.
fn encode(text: &str) -> String {
    text.bytes()
        .map(|byte| match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => (byte as char).to_string(),
            _ => format!("%{byte:02X}"),
        })
        .collect()
}

/// A rating key is digits; anything else never reaches a Plex URL.
pub fn sanitize_key(key: &str) -> Option<&str> {
    (!key.is_empty() && key.len() <= 20 && key.bytes().all(|byte| byte.is_ascii_digit())).then_some(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_edit_removes_each_tag_of_a_list_on_its_own() {
        let pairs = [("title.value".to_string(), "Jump & Hump".to_string()), ("genre[].tag.tag-".to_string(), format!("Pornography{TAG_LIST}Sex, Adult"))];
        assert_eq!(edit_query(&pairs), "title.value=Jump%20%26%20Hump&genre%5B%5D.tag.tag-=Pornography,Sex%2C%20Adult");
    }

    #[test]
    fn rating_keys_are_digits_only() {
        assert_eq!(sanitize_key("4012"), Some("4012"));
        assert_eq!(sanitize_key("../accounts"), None);
        assert_eq!(sanitize_key(""), None);
        assert_eq!(sanitize_key("12?x=1"), None);
    }

    #[test]
    fn decodes_an_episode_with_markers_chapters_and_streams() {
        let json = r#"{"MediaContainer":{"Metadata":[{"ratingKey":"41","type":"episode","title":"A","grandparentTitle":"Show","parentIndex":1,"index":41,
            "duration":1410000,"summary":"Goku trains.",
            "Marker":[{"type":"intro","startTimeOffset":0,"endTimeOffset":90000}],
            "Chapter":[{"tag":"Recap","startTimeOffset":90000,"endTimeOffset":140000}],
            "Media":[{"Part":[{"id":7,"key":"/library/parts/7/1/file.mkv","file":"/data/a.mkv",
              "Stream":[{"id":9,"streamType":3,"index":2,"codec":"ass","languageCode":"eng"}]}]}],
            "Role":[{"tag":"Masako Nozawa","role":"Goku"}]}]}}"#;
        let container: Envelope<MetadataContainer> = serde_json::from_str(json).unwrap();
        let item = &container.container.metadata[0];
        assert_eq!(item.label(), "S1 · E41");
        assert_eq!(item.plex_markers()[0].end_ms, 90_000);
        assert_eq!(item.plex_chapters()[0].title, "Recap");
        let stream = &item.part().unwrap().streams[0];
        assert!(stream.is_subtitle() && stream.is_text());
        assert_eq!(item.roles[0].role.as_deref(), Some("Goku"));
    }
}
