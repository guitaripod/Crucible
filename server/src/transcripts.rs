//! The dialogue of the library's episodes and films, kept in words so a line someone remembers finds where it is said.
//! It is a copy that can always be read again: its own file beside the database, bounded in size, without what left the
//! library, the ones no search touched for longest going first.

use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::sync::{Mutex, PoisonError};

use rusqlite::{params, Connection, OptionalExtension};

use crate::dialogue::Line;
use crate::store::now;
use crate::words;

/// Bytes of dialogue kept at most, about seven thousand episodes; its index takes about as much again.
const MOST_BYTES: i64 = 256 << 20;
/// Seconds the dialogue of a title that left the library is kept, in case its drive is only unplugged.
const GONE_FOR: i64 = 30 * 24 * 3600;

const SCHEMA: &str = "
PRAGMA journal_mode = WAL;
CREATE TABLE IF NOT EXISTS transcripts (
    id INTEGER PRIMARY KEY,
    rating_key TEXT NOT NULL UNIQUE,
    updated INTEGER NOT NULL,
    seen INTEGER NOT NULL,
    used INTEGER NOT NULL,
    lines TEXT NOT NULL
);
CREATE VIRTUAL TABLE IF NOT EXISTS spoken USING fts5(words, content='', contentless_delete=1, tokenize='porter unicode61 remove_diacritics 2');
";

pub struct Transcripts {
    connection: Mutex<Connection>,
}

fn packed(lines: &[Line]) -> String {
    lines.iter().map(|line| format!("{}\t{}", line.start_ms, line.text)).collect::<Vec<_>>().join("\n")
}

fn unpacked(text: &str) -> Vec<Line> {
    text.lines().filter_map(|line| line.split_once('\t')).filter_map(|(at, text)| Some(Line { start_ms: at.parse().ok()?, text: text.into() })).collect()
}

impl Transcripts {
    pub fn open(path: &Path) -> rusqlite::Result<Self> {
        Self::with(Connection::open(path)?)
    }

    pub fn in_memory() -> rusqlite::Result<Self> {
        Self::with(Connection::open_in_memory()?)
    }

    fn with(connection: Connection) -> rusqlite::Result<Self> {
        connection.busy_timeout(std::time::Duration::from_secs(5))?;
        connection.execute_batch(SCHEMA)?;
        Ok(Transcripts { connection: Mutex::new(connection) })
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Connection> {
        self.connection.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Keeps the lines of an item as Plex last changed it at `updated`; none at all says it was looked at and has none
    /// that are quick to read.
    pub fn keep(&self, rating_key: &str, updated: i64, lines: &[Line]) -> rusqlite::Result<()> {
        let mut connection = self.lock();
        let change = connection.transaction()?;
        forget(&change, rating_key)?;
        change.execute(
            "INSERT INTO transcripts (rating_key, updated, seen, used, lines) VALUES (?1, ?2, ?3, ?3, ?4)",
            params![rating_key, updated, now(), packed(lines)],
        )?;
        let words = lines.iter().map(|line| words::plain(&line.text)).collect::<Vec<_>>().join("\n");
        change.execute("INSERT INTO spoken (rowid, words) VALUES (?1, ?2)", params![change.last_insert_rowid(), words])?;
        change.commit()
    }

    /// The lines kept for an item as Plex last changed it at `updated`: none at all when it was looked at and has none
    /// that are quick to read, nothing when it was not looked at since.
    pub fn lines(&self, rating_key: &str, updated: i64) -> rusqlite::Result<Option<Vec<Line>>> {
        let connection = self.lock();
        let kept: Option<String> = connection
            .query_row("SELECT lines FROM transcripts WHERE rating_key = ?1 AND updated = ?2", params![rating_key, updated], |row| row.get(0))
            .optional()?;
        connection.execute("UPDATE transcripts SET used = ?2 WHERE rating_key = ?1", params![rating_key, now()])?;
        Ok(kept.map(|kept| unpacked(&kept)))
    }

    /// Every item looked at, with when Plex had last changed it.
    pub fn looked_at(&self) -> rusqlite::Result<HashMap<String, i64>> {
        let connection = self.lock();
        let mut statement = connection.prepare("SELECT rating_key, updated FROM transcripts")?;
        let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
        rows.collect()
    }

    /// The items in which most of the rarest of `words` are said, best first, with their lines.
    pub fn saying(&self, words: &str, most: usize) -> rusqlite::Result<Vec<(String, Vec<Line>)>> {
        let wanted: Vec<String> = words::telling(words).into_iter().map(|word| format!("\"{word}\"")).collect();
        if wanted.is_empty() {
            return Ok(Vec::new());
        }
        let connection = self.lock();
        let mut statement = connection.prepare(
            "SELECT rating_key, lines FROM (SELECT rowid AS id, rank FROM spoken WHERE spoken MATCH ?1 ORDER BY rank LIMIT ?2) JOIN transcripts USING (id) ORDER BY rank",
        )?;
        let rows = statement.query_map(params![wanted.join(" OR "), most as i64], |row| Ok((row.get::<_, String>(0)?, unpacked(&row.get::<_, String>(1)?))))?;
        rows.collect()
    }

    /// Marks what is still in the library, and drops what left it a month ago and whatever is over the size kept.
    pub fn tidy(&self, library: &HashSet<String>) -> rusqlite::Result<()> {
        self.tidy_to(library, now(), MOST_BYTES)
    }

    fn tidy_to(&self, library: &HashSet<String>, at: i64, most: i64) -> rusqlite::Result<()> {
        let mut connection = self.lock();
        let change = connection.transaction()?;
        let kept: Vec<(String, i64, i64)> = {
            let mut statement = change.prepare("SELECT rating_key, seen, length(CAST(lines AS BLOB)) FROM transcripts ORDER BY used DESC, id DESC")?;
            let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?;
            rows.collect::<rusqlite::Result<_>>()?
        };
        let mut total = 0;
        for (rating_key, seen, bytes) in kept {
            let here = library.contains(&rating_key);
            total += bytes;
            if (!here && at - seen > GONE_FOR) || (bytes > 0 && total > most) {
                forget(&change, &rating_key)?;
            } else if here {
                change.execute("UPDATE transcripts SET seen = ?2 WHERE rating_key = ?1", params![rating_key, at])?;
            }
        }
        change.commit()
    }

    /// Whether there is room for more dialogue; a full shelf is not read on into, or each new title would push out one
    /// that is read again the next time.
    pub fn has_room(&self) -> rusqlite::Result<bool> {
        let bytes: i64 = self.lock().query_row("SELECT COALESCE(SUM(length(CAST(lines AS BLOB))), 0) FROM transcripts", [], |row| row.get(0))?;
        Ok(bytes < MOST_BYTES / 10 * 9)
    }
}

fn forget(connection: &Connection, rating_key: &str) -> rusqlite::Result<()> {
    connection.execute("DELETE FROM spoken WHERE rowid IN (SELECT id FROM transcripts WHERE rating_key = ?1)", params![rating_key])?;
    connection.execute("DELETE FROM transcripts WHERE rating_key = ?1", params![rating_key])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn said(texts: &[&str]) -> Vec<Line> {
        texts.iter().enumerate().map(|(place, text)| Line { start_ms: place as u64 * 1000, text: text.to_string() }).collect()
    }

    #[test]
    fn finds_who_says_it_and_keeps_only_the_latest_reading() {
        let shelf = Transcripts::in_memory().unwrap();
        shelf.keep("1", 5, &said(&["Good morning.", "Bears. Beets. Battlestar Galactica."])).unwrap();
        shelf.keep("2", 5, &said(&["Good morning.", "I like bears."])).unwrap();
        shelf.keep("3", 5, &[]).unwrap();
        let found = shelf.saying("the one with bears beets battlestar", 5).unwrap();
        assert_eq!(found.iter().map(|(key, _)| key.as_str()).collect::<Vec<_>>(), ["1", "2"]);
        assert_eq!(found[0].1[1].start_ms, 1000);
        shelf.keep("1", 6, &said(&["Something else."])).unwrap();
        assert_eq!(shelf.saying("battlestar", 5).unwrap(), Vec::new());
        assert_eq!(shelf.looked_at().unwrap(), HashMap::from([("1".into(), 6), ("2".into(), 5), ("3".into(), 5)]));
        assert_eq!(shelf.lines("3", 5).unwrap(), Some(Vec::new()));
        assert_eq!(shelf.lines("1", 5).unwrap(), None);
        assert_eq!(shelf.lines("1", 6).unwrap().unwrap()[0].text, "Something else.");
        assert_eq!(shelf.saying("the of \"", 5).unwrap(), Vec::new());
    }

    #[test]
    fn drops_what_left_the_library_and_what_is_over_the_size_kept() {
        let shelf = Transcripts::in_memory().unwrap();
        for key in ["1", "2", "3"] {
            shelf.keep(key, 5, &said(&["Twenty characters ok"])).unwrap();
        }
        let library = HashSet::from(["2".to_string(), "3".to_string()]);
        shelf.tidy_to(&library, now() + 60, 1000).unwrap();
        assert_eq!(shelf.looked_at().unwrap().len(), 3);
        shelf.tidy_to(&library, now() + GONE_FOR + 60, 1000).unwrap();
        assert_eq!(shelf.looked_at().unwrap().len(), 2);
        shelf.tidy_to(&library, now(), 30).unwrap();
        assert_eq!(shelf.looked_at().unwrap().keys().collect::<Vec<_>>(), ["3"]);
        assert_eq!(shelf.saying("characters", 5).unwrap().len(), 1);
    }
}
