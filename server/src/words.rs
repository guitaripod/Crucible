//! Ranking short texts by the words they share with a search, rarer words counting for more (BM25), ignoring case,
//! accents and common endings.

use std::collections::HashMap;

/// Words too common to say anything about what a text is about.
const EMPTY: &[&str] = &[
    "a", "an", "and", "are", "as", "at", "be", "but", "by", "episode", "film", "for", "from", "gets", "has", "have", "he", "her", "him", "his", "in", "into",
    "is", "it", "its", "movie", "of", "on", "one", "or", "scene", "she", "show", "that", "the", "their", "them", "they", "this", "to", "was", "were", "what",
    "when", "where", "which", "who", "with",
];

/// How quickly repeats of a word stop counting, and how much a long text is held against it.
const SATURATION: f64 = 1.2;
const LENGTH: f64 = 0.6;

/// A letter without its accent, for the Latin letters titles and searches commonly mix.
fn unaccented(letter: char) -> char {
    match letter {
        'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
        'ç' | 'ć' | 'č' => 'c',
        'ď' | 'đ' | 'ð' => 'd',
        'è'..='ë' | 'ē' | 'ė' | 'ę' | 'ě' => 'e',
        'ì'..='ï' | 'ī' | 'į' | 'ı' => 'i',
        'ł' => 'l',
        'ñ' | 'ń' | 'ň' => 'n',
        'ò'..='ö' | 'ø' | 'ō' | 'ő' => 'o',
        'ř' => 'r',
        'ś' | 'š' | 'ş' => 's',
        'ť' | 'ţ' => 't',
        'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
        'ý' | 'ÿ' => 'y',
        'ź' | 'ż' | 'ž' => 'z',
        other => other,
    }
}

/// `text` in lower case without accents or punctuation, its words one space apart.
pub fn plain(text: &str) -> String {
    let folded: String = text.to_lowercase().chars().filter(|letter| !matches!(letter, '\'' | '’')).map(unaccented).collect();
    folded.split(|letter: char| !letter.is_alphanumeric()).filter(|word| !word.is_empty()).collect::<Vec<_>>().join(" ")
}

/// A word without the ending that changes with its use, so "catches" finds "catch" and "party" finds "parties".
fn stem(word: &str) -> String {
    let long = word.chars().count();
    if let Some(root) = word.strip_suffix("ies").filter(|_| long > 4) {
        return format!("{root}y");
    }
    for ending in ["ing", "ed", "es", "s"] {
        if let Some(root) = word.strip_suffix(ending).filter(|root| root.chars().count() >= 3 && !root.ends_with('s')) {
            return root.trim_end_matches('e').to_string();
        }
    }
    word.strip_suffix('e').filter(|_| long > 3).unwrap_or(word).to_string()
}

/// The words of `text` that say something about what it is about, plain and each once.
pub fn telling(text: &str) -> Vec<String> {
    let mut words: Vec<String> = plain(text).split(' ').filter(|word| !word.is_empty() && !EMPTY.contains(word)).map(String::from).collect();
    words.sort_unstable();
    words.dedup();
    words
}

/// How many of the `wanted` words `text` holds in some form.
pub fn shared(wanted: &[String], text: &str) -> usize {
    let held = terms(text);
    let mut wanted: Vec<String> = wanted.iter().map(|word| stem(word)).collect();
    wanted.dedup();
    wanted.iter().filter(|word| held.contains(word)).count()
}

fn terms(text: &str) -> Vec<String> {
    plain(text).split(' ').filter(|word| !word.is_empty() && !EMPTY.contains(word)).map(stem).collect()
}

/// Texts ready to be ranked, each known by its place.
#[derive(Default)]
pub struct Ranking {
    holders: HashMap<String, Vec<(usize, u32)>>,
    lengths: Vec<usize>,
    average: f64,
}

impl Ranking {
    pub fn of(texts: impl Iterator<Item = String>) -> Ranking {
        let mut ranking = Ranking::default();
        for (place, text) in texts.enumerate() {
            let mut counts: HashMap<String, u32> = HashMap::new();
            let terms = terms(&text);
            ranking.lengths.push(terms.len());
            for term in terms {
                *counts.entry(term).or_default() += 1;
            }
            for (term, count) in counts {
                ranking.holders.entry(term).or_default().push((place, count));
            }
        }
        ranking.average = ranking.lengths.iter().sum::<usize>() as f64 / ranking.lengths.len().max(1) as f64;
        ranking
    }

    /// How well each text that shares a word with `query` fits it. A word given twice counts once.
    pub fn scores(&self, query: &str) -> HashMap<usize, f64> {
        let mut wanted = terms(query);
        wanted.sort_unstable();
        wanted.dedup();
        let mut scores = HashMap::new();
        for holders in wanted.iter().filter_map(|term| self.holders.get(term)) {
            let rarity = (1.0 + (self.lengths.len() as f64 - holders.len() as f64 + 0.5) / (holders.len() as f64 + 0.5)).ln();
            for (place, count) in holders {
                let length = 1.0 - LENGTH + LENGTH * self.lengths[*place] as f64 / self.average.max(1.0);
                let count = *count as f64;
                *scores.entry(*place).or_insert(0.0) += rarity * count * (SATURATION + 1.0) / (count + SATURATION * length);
            }
        }
        scores
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ignores_case_accents_and_endings() {
        assert_eq!(plain("Pokémon: Meredith's  Hair!"), "pokemon merediths hair");
        for (one, other) in [("catches", "catch"), ("parties", "party"), ("flames", "flame"), ("burning", "burned"), ("fires", "fire")] {
            assert_eq!(stem(one), stem(other), "{one} and {other}");
        }
        assert_eq!(stem("boss"), "boss");
    }

    #[test]
    fn the_text_that_shares_the_rarer_words_ranks_first() {
        let texts = ["A party at the office.", "Meredith's hair catches on fire at a party.", "A fire drill."];
        let scores = Ranking::of(texts.iter().map(|text| text.to_string())).scores("the hair that caught fire at the party");
        let best = scores.iter().max_by(|a, b| a.1.total_cmp(b.1)).map(|(place, _)| *place);
        assert_eq!(best, Some(1));
        assert!(Ranking::of(std::iter::empty()).scores("anything").is_empty());
    }
}
