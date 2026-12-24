//! Faces for the performers research writes: Plex knows no picture of anyone in an Other Videos library, so each shows
//! as a grey figure. ThePornDB has a cropped face for most performers, and Plex keeps one picture per person, so one
//! write gives a performer their face on every video of theirs.

use std::collections::HashMap;

use super::apply::is_image;
use super::catalog::{fold, Catalog, CatalogError, Performer, SITE};
use super::record::Desired;
use super::web::{Web, WebError};
use super::work::WorkRecord;
use crate::plex::{Item, Person};
use crate::store::SportsItem;

/// How many of a performer's works are opened in the catalog to tell which of several people of one name they are.
const WORKS_OPENED: usize = 3;
/// The shortest other name, folded, that identifies a performer on its own.
const LEAST_ALIAS: usize = 7;

/// A performer as research wrote them: the files they are in, and those files' pages in the catalog.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Credit {
    pub files: Vec<String>,
    /// `scenes/…` or `movies/…`, as the catalog's API opens them.
    pub pages: Vec<String>,
}

/// The performers of the files research wrote, by folded name.
pub fn credits(rows: &[SportsItem]) -> HashMap<String, Credit> {
    let mut credits: HashMap<String, Credit> = HashMap::new();
    for row in rows.iter().filter(|row| row.state == "matched") {
        let Some(applied) = row.applied.as_deref().and_then(|text| serde_json::from_str::<Desired>(text).ok()) else { continue };
        let record = row.record.as_deref().and_then(|text| serde_json::from_str::<WorkRecord>(text).ok());
        let pages: Vec<String> = record.iter().flat_map(|record| &record.sources).filter_map(|source| catalog_page(source)).collect();
        for name in &applied.cast {
            let credit = credits.entry(fold(name)).or_default();
            credit.files.push(row.rating_key.clone());
            credit.pages.extend(pages.iter().cloned());
        }
    }
    credits
}

/// The API path of a scene's or movie's page in the catalog, when `source` is one.
fn catalog_page(source: &str) -> Option<String> {
    let path = source.strip_prefix(SITE)?.trim_matches('/');
    let (shelf, slug) = path.split_once('/')?;
    let plain = !slug.is_empty() && slug.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'));
    (matches!(shelf, "scenes" | "movies") && plain).then(|| path.to_string())
}

/// Whether Plex shows its grey figure for a person.
pub fn is_faceless(person: &Person) -> bool {
    person.thumb.as_deref().is_none_or(|thumb| thumb.is_empty() || thumb.starts_with("/:/resources/"))
}

/// What a search for a name says about whose face it is.
#[derive(Debug, PartialEq, Eq)]
enum Match {
    /// The one performer of that name.
    Sure(String),
    /// Nobody or several people have the name; the one performer also known by it, when there is one.
    Unsure(Option<String>),
}

/// Whose face `name` is among the performers a search found. Only a name written out in full counts, never one that
/// merely looks like it, and several performers of one name are never guessed between.
fn choose(name: &str, found: &[Performer]) -> Match {
    let wanted = fold(name);
    let named: Vec<&Performer> = found.iter().filter(|performer| performer.names.iter().any(|known| fold(known) == wanted)).collect();
    match named.as_slice() {
        [only] => only.face.clone().map_or(Match::Unsure(None), Match::Sure),
        [] if wanted.len() >= LEAST_ALIAS && name.trim().contains(' ') => {
            let also: Vec<&Performer> = found.iter().filter(|performer| performer.aliases.iter().any(|known| fold(known) == wanted)).collect();
            Match::Unsure(if let [only] = also.as_slice() { only.face.clone() } else { None })
        }
        _ => Match::Unsure(None),
    }
}

/// The address of a performer's face in the catalog, or none when it has none or cannot tell whose it is. A name that
/// is several people's, or nobody's, is settled by the works of theirs the library has, which the catalog links to the
/// very person.
pub async fn face(catalog: &Catalog, name: &str, credit: &Credit) -> Result<Option<String>, CatalogError> {
    let other = match choose(name, &catalog.performers(name).await?) {
        Match::Sure(face) => return Ok(Some(face)),
        Match::Unsure(other) => other,
    };
    let wanted = fold(name);
    for page in credit.pages.iter().take(WORKS_OPENED) {
        let Some(entry) = catalog.entry(page).await? else { continue };
        if let Some((_, face)) = entry.faces.into_iter().find(|(credited, _)| fold(credited) == wanted) {
            return Ok(Some(face));
        }
    }
    Ok(other)
}

/// Whether the face is a picture, so Plex is never given an address that shows nothing; an error when its server could
/// not be reached to tell.
pub async fn opens(web: &Web, face: &str) -> Result<bool, WebError> {
    match web.fetch(face).await {
        Ok((_, _, bytes)) => Ok(is_image(&bytes)),
        Err(WebError::Status(_, 400..=428)) => Ok(false),
        Err(error) => Err(error),
    }
}

/// Whether a catalog's failure is about the one performer asked for, so the rest can still be looked up.
pub fn only_this_one(error: &CatalogError) -> bool {
    matches!(error, CatalogError::Status(_) | CatalogError::Shape)
}

/// The edit that gives `name` a face on `item`: the whole cast in its order, since Plex moves the people an edit names
/// to the front, or none when the item no longer has them.
pub fn face_pairs(item: &Item, name: &str, face: &str) -> Option<Vec<(String, String)>> {
    let mut pairs = Vec::new();
    let mut found = false;
    for (index, role) in item.roles.iter().enumerate() {
        pairs.push((format!("actor[{index}].tag.tag"), role.tag.clone()));
        if let Some(part) = role.role.as_ref().filter(|part| !part.is_empty()) {
            pairs.push((format!("actor[{index}].tagging.text"), part.clone()));
        }
        if role.tag == name {
            found = true;
            pairs.push((format!("actor[{index}].tag.thumb"), face.to_string()));
        }
    }
    pairs.push(("actor.locked".into(), "1".into()));
    found.then_some(pairs)
}

#[cfg(test)]
mod tests {
    use super::super::catalog::tests::catalog;
    use super::*;
    use crate::plex::Role;

    fn performer(name: &str, aliases: &[&str], face: Option<&str>) -> Performer {
        Performer { names: vec![name.into()], aliases: aliases.iter().map(|alias| alias.to_string()).collect(), face: face.map(str::to_string) }
    }

    #[test]
    fn only_one_performer_of_the_very_name_is_sure() {
        let jane = performer("Jane Doe", &["Janet Doering"], Some("https://a/jane.jpg"));
        let other = performer("Jane Doe", &[], Some("https://a/other.jpg"));
        let alike = performer("Jane Doel", &[], Some("https://a/doel.jpg"));
        assert_eq!(choose("jane doe", &[alike.clone(), jane.clone()]), Match::Sure("https://a/jane.jpg".into()));
        assert_eq!(choose("Jane Doe", &[jane.clone(), other]), Match::Unsure(None));
        assert_eq!(choose("Jane Doe", &[alike]), Match::Unsure(None));
        assert_eq!(choose("Janet Doering", std::slice::from_ref(&jane)), Match::Unsure(Some("https://a/jane.jpg".into())));
        assert_eq!(choose("Janet Doering", &[jane, performer("X", &["Janet Doering"], None)]), Match::Unsure(None));
        assert_eq!(choose("Al D", &[performer("Alex Dee", &["Al D"], Some("https://a/al.jpg"))]), Match::Unsure(None));
        assert_eq!(choose("Kim Roe", &[performer("Kim Roe", &[], None)]), Match::Unsure(None));
    }

    #[tokio::test]
    async fn a_name_several_people_have_is_settled_by_the_works_in_the_library() {
        let (url, _) = catalog("good").await;
        let catalog = Catalog::at(&url, "good");
        let none = Credit::default();
        assert_eq!(face(&catalog, "Solo Star", &none).await.unwrap().as_deref(), Some("https://cdn.theporndb.net/solo.jpg"));
        assert_eq!(face(&catalog, "Jane Doe", &none).await.unwrap(), None);
        let known = Credit { files: vec!["1".into()], pages: vec!["scenes/gone".into(), "scenes/brazzers-office-hours".into()] };
        assert_eq!(face(&catalog, "Jane Doe", &known).await.unwrap().as_deref(), Some("https://cdn.theporndb.net/jane.jpg"));
        assert_eq!(face(&catalog, "Jane D", &known).await.unwrap().as_deref(), Some("https://cdn.theporndb.net/jane.jpg"));
        assert_eq!(face(&catalog, "John Smith", &known).await.unwrap(), None);
    }

    #[test]
    fn credits_come_from_what_research_wrote() {
        let row = |key: &str, state: &str| SportsItem {
            rating_key: key.into(),
            section: "3".into(),
            file: "/a.mp4".into(),
            state: state.into(),
            title: "A".into(),
            record: Some(r#"{"identified":true,"sources":["https://theporndb.net/scenes/a-b","https://theporndb.net/scenes/../x","https://example.com/scenes/c"]}"#.into()),
            applied: Some(r#"{"title":"A","cast":["Jane Doe"]}"#.into()),
            note: String::new(),
            tries: 0,
            next_try: 0,
            updated: 0,
            seconds: 0,
            searches: 0,
            reads: 0,
            original: None,
        };
        let credits = credits(&[row("1", "matched"), row("2", "edited")]);
        assert_eq!(credits["janedoe"], Credit { files: vec!["1".into()], pages: vec!["scenes/a-b".into()] });
    }

    #[test]
    fn a_face_is_written_with_the_cast_in_its_order() {
        let role = |tag: &str, role: Option<&str>| Role { tag: tag.into(), role: role.map(str::to_string) };
        let item = Item { roles: vec![role("John Smith", Some("The boss")), role("Jane Doe", Some(""))], ..Item::default() };
        let pairs = face_pairs(&item, "Jane Doe", "https://a/jane.jpg").unwrap();
        let shown: Vec<String> = pairs.iter().map(|(name, value)| format!("{name}={value}")).collect();
        assert_eq!(
            shown,
            ["actor[0].tag.tag=John Smith", "actor[0].tagging.text=The boss", "actor[1].tag.tag=Jane Doe", "actor[1].tag.thumb=https://a/jane.jpg", "actor.locked=1"]
        );
        assert_eq!(face_pairs(&item, "Kim Roe", "https://a/kim.jpg"), None);
    }

    #[test]
    fn plexs_grey_figure_is_no_face() {
        let person = |thumb: Option<&str>| Person { title: "Jane Doe".into(), thumb: thumb.map(str::to_string) };
        assert!(is_faceless(&person(None)) && is_faceless(&person(Some("/:/resources/actor-icon.png?t=-1"))));
        assert!(!is_faceless(&person(Some("https://a/jane.jpg"))));
    }
}
