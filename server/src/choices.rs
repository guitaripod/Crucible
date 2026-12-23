//! What each person chose in Crucible (which scores, comments and spoilers to cover, and for which titles), kept once so
//! all of their devices show the same. A choice is a short text under a name, with when the person made it; between two
//! devices the later one wins, choice by choice, so a change made offline lands without undoing the others. The server
//! never reads a choice: it only keeps it for the person who made it.

use std::collections::{BTreeMap, HashMap};
use std::sync::{Mutex, PoisonError};

use serde::{Deserialize, Serialize};
use tokio::sync::Notify;

use crate::store::hash_token;

/// The most choices one person may keep: every setting and an exception for more titles than anyone sets by hand.
pub const MOST_CHOICES: usize = 4000;
const LONGEST_NAME: usize = 160;
const LONGEST_VALUE: usize = 400;

/// One choice as a device sends and gets it: its text, or none for one the person took back, and when they made it, in
/// milliseconds since 1970.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Choice {
    pub value: Option<String>,
    pub changed: i64,
}

pub type Choices = BTreeMap<String, Choice>;

/// Every choice of one person, with a number that grows whenever any of them changes.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Book {
    pub revision: i64,
    pub choices: Choices,
}

/// Whether a device may keep a choice under this name with this text.
pub fn is_sound(name: &str, choice: &Choice) -> bool {
    !name.is_empty()
        && name.len() <= LONGEST_NAME
        && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'-' | b'_' | b'/' | b':'))
        && choice.value.as_ref().is_none_or(|value| value.len() <= LONGEST_VALUE && !value.chars().any(char::is_control))
        && choice.changed > 0
}

/// The choices among `sent` that are later than what is kept. A device whose clock runs ahead gets the server's time, so
/// one wrong clock cannot make a choice nobody can change again.
pub fn later(kept: &Choices, sent: Choices, now_ms: i64) -> Choices {
    sent.into_iter()
        .map(|(name, choice)| (name, Choice { changed: choice.changed.min(now_ms), ..choice }))
        .filter(|(name, choice)| kept.get(name).is_none_or(|known| known.changed < choice.changed && known.value != choice.value))
        .collect()
}

/// The name a person's choices are kept under: from their plex.tv account when the token has one, which is the same on all
/// of their devices, and else from the token itself, which is what Plex gives someone the server is shared with, once.
pub fn person(account: Option<&str>, token: &str) -> String {
    match account {
        Some(account) => format!("account:{}", &hash_token(account)[..32]),
        None => format!("share:{}", &hash_token(token)[..32]),
    }
}

/// Wakes a person's waiting devices when one of their choices changes.
#[derive(Default)]
pub struct Bell {
    rings: Mutex<HashMap<String, std::sync::Arc<Notify>>>,
}

impl Bell {
    pub fn of(&self, person: &str) -> std::sync::Arc<Notify> {
        self.rings.lock().unwrap_or_else(PoisonError::into_inner).entry(person.to_string()).or_default().clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn choice(value: &str, changed: i64) -> Choice {
        Choice { value: Some(value.into()), changed }
    }

    #[test]
    fn the_later_choice_wins_and_the_others_stay() {
        let kept = Choices::from([("cover.scores".into(), choice("always", 100)), ("cover.comments".into(), choice("shown", 300))]);
        let sent = Choices::from([("cover.scores".into(), choice("shown", 200)), ("cover.comments".into(), choice("always", 200))]);
        assert_eq!(later(&kept, sent, 1000), Choices::from([("cover.scores".into(), choice("shown", 200))]));
    }

    #[test]
    fn a_choice_sent_again_changes_nothing() {
        let kept = Choices::from([("cover.scores".into(), choice("always", 100))]);
        assert!(later(&kept, kept.clone(), 1000).is_empty());
        assert!(later(&kept, Choices::from([("cover.scores".into(), choice("always", 500))]), 1000).is_empty());
    }

    #[test]
    fn a_clock_that_runs_ahead_is_held_to_the_servers() {
        let taken = later(&Choices::new(), Choices::from([("cover.scores".into(), choice("always", 9_000))]), 1000);
        assert_eq!(taken["cover.scores"].changed, 1000);
        let next = later(&taken, Choices::from([("cover.scores".into(), choice("shown", 1001))]), 2000);
        assert_eq!(next["cover.scores"], choice("shown", 1001));
    }

    #[test]
    fn a_choice_taken_back_is_a_change_like_any_other() {
        let kept = Choices::from([("cover.title/abc/41".into(), choice("open", 100))]);
        let sent = Choices::from([("cover.title/abc/41".into(), Choice { value: None, changed: 200 })]);
        assert_eq!(later(&kept, sent.clone(), 1000), sent);
    }

    #[test]
    fn only_short_plain_choices_are_kept() {
        assert!(is_sound("cover.title/abc-1/41", &choice("shield", 1)));
        assert!(!is_sound("", &choice("shield", 1)));
        assert!(!is_sound("cover scores", &choice("shield", 1)));
        assert!(!is_sound("cover.scores", &choice(&"x".repeat(401), 1)));
        assert!(!is_sound("cover.scores", &choice("a\nb", 1)));
        assert!(!is_sound("cover.scores", &choice("always", 0)));
        assert!(!is_sound(&"x".repeat(161), &choice("always", 1)));
    }

    #[test]
    fn a_person_is_their_account_on_every_device_and_never_the_token_itself() {
        assert_eq!(person(Some("uuid-1"), "phone-token"), person(Some("uuid-1"), "tv-token"));
        assert_ne!(person(None, "one"), person(None, "other"));
        assert_ne!(person(Some("one"), "one"), person(None, "one"));
        assert!(!person(None, "secret").contains("secret"));
    }
}
