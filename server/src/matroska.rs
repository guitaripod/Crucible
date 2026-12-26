//! A text subtitle track read straight out of a Matroska file by the file's own index, a few kilobytes for each line,
//! instead of having ffmpeg read the whole video for it: seconds from a hard disk where a large film takes minutes.
//! It reads only what it is sure of and gives up on anything else, which ffmpeg then reads.

use std::fs::File;
use std::io;
use std::path::Path;

use crate::dialogue::{spoken, Line};

const EBML: u64 = 0x1A45_DFA3;
const SEGMENT: u64 = 0x1853_8067;
const SEEK_HEAD: u64 = 0x114D_9B74;
const SEEK: u64 = 0x4DBB;
const SEEK_ID: u64 = 0x53AB;
const SEEK_POSITION: u64 = 0x53AC;
const INFO: u64 = 0x1549_A966;
const TIMESTAMP_SCALE: u64 = 0x2AD7B1;
const TRACKS: u64 = 0x1654_AE6B;
const TRACK_ENTRY: u64 = 0xAE;
const TRACK_NUMBER: u64 = 0xD7;
const CODEC_ID: u64 = 0x86;
const CONTENT_ENCODINGS: u64 = 0x6D80;
const CUES: u64 = 0x1C53_BB6B;
const CUE_POINT: u64 = 0xBB;
const CUE_TIME: u64 = 0xB3;
const CUE_POSITIONS: u64 = 0xB7;
const CUE_TRACK: u64 = 0xF7;
const CUE_CLUSTER: u64 = 0xF1;
const CUE_RELATIVE: u64 = 0xF0;
const BLOCK_GROUP: u64 = 0xA0;
const BLOCK: u64 = 0xA1;
const SIMPLE_BLOCK: u64 = 0xA3;

/// The most an index or track list may take; more is not one this reads.
const MOST_HEADER: u64 = 64 << 20;
/// Bytes read for one line, which nearly every line fits.
const LINE_READ: usize = 1024;
/// The bytes a cluster's own header may take: its four-byte id and a size of one to eight.
const CLUSTER_HEADER: std::ops::RangeInclusive<usize> = 5..=12;
/// Index entries a track needs before its index is taken to list every line rather than a few to seek by.
const FEWEST_LINES: usize = 20;

/// One element: its id and where its contents are in the bytes it was read from.
struct Element {
    id: u64,
    start: usize,
    size: u64,
}

/// A number of variable length at `at`: its value, with the length marker kept for an id, and the bytes it takes.
fn number(bytes: &[u8], at: usize, keeps_marker: bool) -> Option<(u64, usize)> {
    let first = *bytes.get(at)?;
    let length = first.leading_zeros() as usize + 1;
    if length > 8 {
        return None;
    }
    let mut value = if keeps_marker { first as u64 } else { first as u64 & ((1u64 << (8 - length)) - 1) };
    for byte in bytes.get(at + 1..at + length)? {
        value = value << 8 | *byte as u64;
    }
    Some((value, length))
}

fn element(bytes: &[u8], at: usize) -> Option<Element> {
    let (id, id_length) = number(bytes, at, true)?;
    let (size, size_length) = number(bytes, at + id_length, false)?;
    Some(Element { id, start: at + id_length + size_length, size })
}

/// The elements inside `bytes`, each with its contents, up to the first that does not fit.
fn elements(bytes: &[u8]) -> impl Iterator<Item = (u64, &[u8])> {
    let mut at = 0;
    std::iter::from_fn(move || {
        let found = element(bytes, at)?;
        let end = found.start.checked_add(usize::try_from(found.size).ok()?)?;
        let contents = bytes.get(found.start..end)?;
        at = end;
        Some((found.id, contents))
    })
}

fn child(bytes: &[u8], id: u64) -> Option<&[u8]> {
    elements(bytes).find(|(found, _)| *found == id).map(|(_, contents)| contents)
}

fn unsigned(bytes: &[u8]) -> Option<u64> {
    (bytes.len() <= 8).then(|| bytes.iter().fold(0, |value, byte| value << 8 | *byte as u64))
}

fn value(bytes: &[u8], id: u64) -> Option<u64> {
    unsigned(child(bytes, id)?)
}

#[cfg(unix)]
fn read_at(file: &File, bytes: &mut [u8], at: u64) -> io::Result<usize> {
    std::os::unix::fs::FileExt::read_at(file, bytes, at)
}

#[cfg(windows)]
fn read_at(file: &File, bytes: &mut [u8], at: u64) -> io::Result<usize> {
    std::os::windows::fs::FileExt::seek_read(file, bytes, at)
}

/// Tells the system the bytes that will be read soon, so a hard disk fetches them all in one sweep instead of turning
/// back for each.
#[cfg(target_os = "linux")]
fn expect(file: &File, places: impl Iterator<Item = u64>, length: usize) {
    use std::os::fd::AsRawFd;
    for at in places {
        unsafe { libc::posix_fadvise(file.as_raw_fd(), at as libc::off_t, length as libc::off_t, libc::POSIX_FADV_WILLNEED) };
    }
}

#[cfg(not(target_os = "linux"))]
fn expect(_: &File, _: impl Iterator<Item = u64>, _: usize) {}

/// Up to `length` bytes from `at`, fewer at the end of the file.
fn read(file: &File, at: u64, length: usize) -> Option<Vec<u8>> {
    let mut bytes = vec![0; length];
    let mut filled = 0;
    while filled < length {
        match read_at(file, &mut bytes[filled..], at + filled as u64).ok()? {
            0 => break,
            count => filled += count,
        }
    }
    bytes.truncate(filled);
    Some(bytes)
}

/// The contents of the element at `at`, when it is the one expected.
fn whole(file: &File, at: u64, id: u64) -> Option<Vec<u8>> {
    let head = read(file, at, 16)?;
    let found = element(&head, 0).filter(|found| found.id == id && found.size <= MOST_HEADER)?;
    read(file, at + found.start as u64, found.size as usize).filter(|contents| contents.len() as u64 == found.size)
}

/// How a line's text is stored.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Format {
    Plain,
    /// The fields of an ASS event, the text after the eighth comma.
    Styled,
}

struct Track {
    number: u64,
    format: Format,
}

/// The track that is the file's `index`th stream, when it is text stored as it is.
fn track(tracks: &[u8], index: u64) -> Option<Track> {
    let entry = elements(tracks).filter(|(id, _)| *id == TRACK_ENTRY).nth(index as usize)?.1;
    let format = match child(entry, CODEC_ID)? {
        b"S_TEXT/UTF8" => Format::Plain,
        b"S_TEXT/ASS" | b"S_TEXT/SSA" => Format::Styled,
        _ => return None,
    };
    child(entry, CONTENT_ENCODINGS).is_none().then_some(Track { number: value(entry, TRACK_NUMBER)?, format })
}

/// Where the index says a line of the track is: its time in the file's units, and its cluster and place in it.
struct Cue {
    time: u64,
    cluster: u64,
    relative: u64,
}

fn cues(index: &[u8], track: u64) -> Option<Vec<Cue>> {
    let mut found = Vec::new();
    for (_, point) in elements(index).filter(|(id, _)| *id == CUE_POINT) {
        let time = value(point, CUE_TIME)?;
        for (_, positions) in elements(point).filter(|(id, _)| *id == CUE_POSITIONS) {
            if value(positions, CUE_TRACK) == Some(track) {
                found.push(Cue { time, cluster: value(positions, CUE_CLUSTER)?, relative: value(positions, CUE_RELATIVE)? });
            }
        }
    }
    (found.len() >= FEWEST_LINES).then_some(found)
}

/// The text of the line whose block starts at `at` in `bytes`: the text, or how many bytes are needed to hold it all.
enum Block<'a> {
    Text(&'a [u8]),
    Needs(usize),
}

fn block(bytes: &[u8], at: usize, track: u64) -> Option<Block<'_>> {
    let outer = element(bytes, at).filter(|outer| matches!(outer.id, BLOCK_GROUP | SIMPLE_BLOCK) && outer.size < 1 << 20)?;
    let inner = if outer.id == BLOCK_GROUP { element(bytes, outer.start).filter(|inner| inner.id == BLOCK && inner.size <= outer.size)? } else { outer };
    let (number, length) = number(bytes, inner.start, false).filter(|(number, _)| *number == track)?;
    debug_assert_eq!(number, track);
    let end = inner.start + inner.size as usize;
    let text = inner.start + length + 3;
    if text > end {
        return None;
    }
    Some(bytes.get(text..end).map_or(Block::Needs(end), Block::Text))
}

/// The bytes of one line. The index counts from the end of the cluster's header, whose length it does not say; reading
/// it would double the seeks, so the block is looked for behind every length a header can have, the last one that was
/// right first.
fn line(file: &File, segment: u64, cue: &Cue, track: u64, header: &mut usize) -> Option<Vec<u8>> {
    let shortest = *CLUSTER_HEADER.start();
    let from = segment + cue.cluster + shortest as u64 + cue.relative;
    let bytes = read(file, from, LINE_READ)?;
    for length in std::iter::once(*header).chain(CLUSTER_HEADER) {
        match block(&bytes, length - shortest, track) {
            Some(Block::Text(text)) => {
                *header = length;
                return Some(text.to_vec());
            }
            Some(Block::Needs(end)) => {
                *header = length;
                let bytes = read(file, from, end)?;
                return match block(&bytes, length - shortest, track)? {
                    Block::Text(text) => Some(text.to_vec()),
                    Block::Needs(_) => None,
                };
            }
            None => {}
        }
    }
    None
}

/// The spoken lines of the file's `stream`th stream, or nothing when this cannot read them all by the file's index.
pub fn lines(path: &Path, stream: u64) -> Option<Vec<Line>> {
    let file = File::open(path).ok()?;
    let head = read(&file, 0, 64 << 10)?;
    let ebml = element(&head, 0).filter(|ebml| ebml.id == EBML)?;
    let segment = element(&head, ebml.start + ebml.size as usize).filter(|segment| segment.id == SEGMENT)?.start;
    let seek_head = element(&head, segment).filter(|found| found.id == SEEK_HEAD)?;
    let seeks = head.get(seek_head.start..seek_head.start + seek_head.size as usize)?;
    let segment = segment as u64;
    let part = |id: u64| -> Option<Vec<u8>> {
        let at = elements(seeks)
            .filter(|(found, _)| *found == SEEK)
            .find(|(_, seek)| value(seek, SEEK_ID) == Some(id))
            .and_then(|(_, seek)| value(seek, SEEK_POSITION))?;
        whole(&file, segment + at, id)
    };
    let track = track(&part(TRACKS)?, stream)?;
    let scale = value(&part(INFO)?, TIMESTAMP_SCALE).unwrap_or(1_000_000);
    let cues = cues(&part(CUES)?, track.number)?;
    let mut header = *CLUSTER_HEADER.end();
    let mut lines = Vec::with_capacity(cues.len());
    expect(&file, cues.iter().map(|cue| segment + cue.cluster + cue.relative), LINE_READ + *CLUSTER_HEADER.end());
    for cue in &cues {
        let text = line(&file, segment, cue, track.number, &mut header)?;
        let text = String::from_utf8_lossy(&text);
        let text = match track.format {
            Format::Plain => &text,
            Format::Styled => text.splitn(9, ',').nth(8)?,
        };
        spoken(&mut lines, cue.time.checked_mul(scale)? / 1_000_000, text);
    }
    lines.sort_by_key(|line: &Line| line.start_ms);
    Some(lines)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn wrap(id: u64, contents: &[u8]) -> Vec<u8> {
        let mut bytes: Vec<u8> = id.to_be_bytes().into_iter().skip_while(|byte| *byte == 0).collect();
        bytes.push(0x08);
        bytes.extend(&(contents.len() as u32).to_be_bytes());
        bytes.extend(contents);
        bytes
    }

    fn amount(id: u64, value: u64) -> Vec<u8> {
        wrap(id, &value.to_be_bytes())
    }

    fn joined(parts: &[Vec<u8>]) -> Vec<u8> {
        parts.concat()
    }

    /// A file of one video and one subtitle track, a cluster for each line, whose index lists the lines when `indexed`.
    fn file(texts: &[String], codec: &str, indexed: bool) -> Vec<u8> {
        let track = |number: u64, codec: &str| wrap(TRACK_ENTRY, &joined(&[amount(TRACK_NUMBER, number), wrap(CODEC_ID, codec.as_bytes())]));
        let info = wrap(INFO, &amount(TIMESTAMP_SCALE, 1_000_000));
        let tracks = wrap(TRACKS, &joined(&[track(1, "V_MPEGH/ISO/HEVC"), track(2, codec)]));
        let seek = |id: u64, at: u64| {
            let id: Vec<u8> = id.to_be_bytes().into_iter().skip_while(|byte| *byte == 0).collect();
            wrap(SEEK, &joined(&[wrap(SEEK_ID, &id), amount(SEEK_POSITION, at)]))
        };
        let seek_head = |cues: u64| {
            let length = wrap(SEEK_HEAD, &joined(&[seek(INFO, 0), seek(TRACKS, 0), seek(CUES, 0)])).len() as u64;
            wrap(SEEK_HEAD, &joined(&[seek(INFO, length), seek(TRACKS, length + info.len() as u64), seek(CUES, cues)]))
        };
        let mut clusters = Vec::new();
        let mut points = Vec::new();
        let first = (seek_head(0).len() + info.len() + tracks.len()) as u64;
        for (place, text) in texts.iter().enumerate() {
            let video = wrap(SIMPLE_BLOCK, &[&[0x81, 0, 0, 0x80][..], &[0xA0; 300][..]].concat());
            let said = wrap(BLOCK_GROUP, &wrap(BLOCK, &[&[0x82, 0, 0, 0][..], text.as_bytes()].concat()));
            let positions = joined(&[
                amount(CUE_TRACK, if indexed { 2 } else { 1 }),
                amount(CUE_CLUSTER, first + clusters.len() as u64),
                amount(CUE_RELATIVE, video.len() as u64),
            ]);
            points.push(wrap(CUE_POINT, &joined(&[amount(CUE_TIME, place as u64 * 2000), wrap(CUE_POSITIONS, &positions)])));
            clusters.extend(wrap(0x1F43_B675, &joined(&[video, said])));
        }
        let body = joined(&[seek_head(first + clusters.len() as u64), info, tracks, clusters, wrap(CUES, &points.concat())]);
        joined(&[wrap(EBML, &[]), wrap(SEGMENT, &body)])
    }

    fn read_back(bytes: &[u8]) -> Option<Vec<Line>> {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("video.mkv");
        std::fs::write(&path, bytes).unwrap();
        lines(&path, 1)
    }

    #[test]
    fn reads_every_line_by_the_index_long_ones_too() {
        let mut texts: Vec<String> = (0..30).map(|line| format!("Line number {line}.")).collect();
        texts[7] = "word ".repeat(600);
        let lines = read_back(&file(&texts, "S_TEXT/UTF8", true)).unwrap();
        assert_eq!(lines.len(), 30);
        assert_eq!(lines[3], Line { start_ms: 6000, text: "Line number 3.".into() });
        assert_eq!(lines[7].text.split(' ').count(), 600);
    }

    #[test]
    fn reads_the_text_of_styled_lines() {
        let texts: Vec<String> = (0..30).map(|line| format!("{line},0,Default,,0,0,0,,{{\\i1}}Well, line {line}")).collect();
        assert_eq!(read_back(&file(&texts, "S_TEXT/ASS", true)).unwrap()[2].text, "Well, line 2");
    }

    #[test]
    fn leaves_what_it_cannot_read_to_ffmpeg() {
        let texts: Vec<String> = (0..30).map(|line| format!("Line {line}")).collect();
        assert!(read_back(&file(&texts, "S_HDMV/PGS", true)).is_none());
        assert!(read_back(&file(&texts, "S_TEXT/UTF8", false)).is_none());
        assert!(read_back(b"not a video at all").is_none());
        let whole = file(&texts, "S_TEXT/UTF8", true);
        for cut in [10, 200, whole.len() / 2, whole.len() - 40] {
            assert!(read_back(&whole[..cut]).is_none(), "cut at {cut}");
        }
    }
}
