//! The moving montage a card plays while the viewer rests on it: a few short, silent scenes of a title cut from its own
//! files at the moments the app names, joined into one small MP4. The app picks the moments, because it knows what would
//! spoil the title for the person asking; this only cuts them. Each scene is kept, so a title looked at again, or whose
//! montage changes by a scene, is joined from what is there; the scenes can be cut again at any time, so they are kept
//! within an age and a size.

use std::io;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime};

use sha2::{Digest, Sha256};
use tokio::process::Command;
use tokio::sync::Semaphore;

use crate::plex::Item;

/// The most scenes one montage may have.
pub const MOST_SCENES: usize = 12;
/// How long each scene plays, in seconds.
const SCENE_LENGTH: f64 = 2.0;
/// The picture's size: a card's, sharp on a 4K screen, and small enough to cut faster than it plays.
const WIDTH: u32 = 960;
const HEIGHT: u32 = 540;
/// How many scenes are cut at once, for everyone together, so a montage never starves Plex of the processor.
const CUTS_AT_ONCE: usize = 4;
const CUT_TIMEOUT: Duration = Duration::from_secs(25);
/// Scenes nobody watched for this long go.
const KEPT_FOR: Duration = Duration::from_secs(30 * 24 * 60 * 60);
/// The most the kept scenes may take, the ones watched longest ago going first: about 3,500 of them.
const KEPT_BYTES: u64 = 512 << 20;
const TIDY_EVERY: Duration = Duration::from_secs(60 * 60);

/// Why a montage could not be made.
#[derive(Debug, thiserror::Error)]
pub enum MontageError {
    #[error("ffmpeg is not installed on this machine")]
    NoTool,
    #[error("the picture cannot be converted: {0}")]
    Unsuited(&'static str),
    #[error("ffmpeg could not cut the scene: {0}")]
    Failed(String),
    #[error("the scenes could not be kept: {0}")]
    Disk(#[from] io::Error),
}

/// How the brightness of a file is coded, which decides what a cut does to show it on any screen.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Light {
    Standard,
    /// HDR10 and Dolby Vision with an HDR10 base.
    Pq,
    Hlg,
}

/// A scene to cut: the file, or its address on the Plex server, and where in it.
#[derive(Clone, Debug)]
pub struct Scene {
    pub input: String,
    /// What names the file whatever address it is read from: the part and its size.
    pub identity: String,
    pub at_ms: u64,
    pub light: Light,
}

/// The brightness of the item's picture, or why its picture cannot be converted.
pub fn light(item: &Item) -> Result<Light, MontageError> {
    let video = item.part().and_then(|part| part.streams.iter().find(|stream| stream.stream_type == 1));
    if video.is_some_and(|video| video.dovi_profile == Some(5)) {
        return Err(MontageError::Unsuited("Dolby Vision without an HDR10 base"));
    }
    Ok(match video.and_then(|video| video.color_trc.as_deref()) {
        Some("smpte2084") => Light::Pq,
        Some("arib-std-b67") => Light::Hlg,
        _ => Light::Standard,
    })
}

/// Cuts scenes and keeps them.
pub struct Montages {
    folder: PathBuf,
    cuts: Semaphore,
    partial: AtomicU64,
}

impl Montages {
    pub fn new(folder: PathBuf) -> Self {
        Montages { folder, cuts: Semaphore::new(CUTS_AT_ONCE), partial: AtomicU64::new(0) }
    }

    /// The scenes, one after the other, as one MP4.
    pub async fn make(&self, scenes: &[Scene]) -> Result<Vec<u8>, MontageError> {
        tokio::fs::create_dir_all(&self.folder).await?;
        let files = futures_util::future::try_join_all(scenes.iter().map(|scene| self.scene(scene))).await?;
        let list = self.temporary("txt");
        let joined = self.temporary("mp4");
        let _tidy = (Removed(list.clone()), Removed(joined.clone()));
        let names: String = files.iter().map(|file| format!("file '{}'\n", file.file_name().unwrap_or_default().to_string_lossy())).collect();
        tokio::fs::write(&list, names).await?;
        let mut join = ffmpeg();
        join.args(["-f", "concat", "-i"]).arg(&list).args(["-c", "copy", "-movflags", "+faststart"]).arg(&joined);
        run(join).await?;
        Ok(tokio::fs::read(&joined).await?)
    }

    /// The kept file of a scene, cut now when there is none.
    async fn scene(&self, scene: &Scene) -> Result<PathBuf, MontageError> {
        let file = self.folder.join(format!("{}.mp4", name(scene)));
        if touch(&file) {
            return Ok(file);
        }
        let _turn = self.cuts.acquire().await.map_err(|_| MontageError::Failed("the server is stopping".into()))?;
        if touch(&file) {
            return Ok(file);
        }
        let partial = self.temporary("mp4");
        let _tidy = Removed(partial.clone());
        let mut cut = ffmpeg();
        cut.args(cut_arguments(scene)).arg(&partial);
        run(cut).await?;
        tokio::fs::rename(&partial, &file).await?;
        Ok(file)
    }

    fn temporary(&self, extension: &str) -> PathBuf {
        self.folder.join(format!("partial-{}-{}.{extension}", std::process::id(), self.partial.fetch_add(1, Ordering::Relaxed)))
    }

    /// Lets go of the scenes past their age or the size, now and every hour for as long as the server runs.
    pub async fn keep_tidy(&self) {
        loop {
            if let Err(error) = tidy(&self.folder, SystemTime::now(), KEPT_FOR, KEPT_BYTES) {
                if error.kind() != io::ErrorKind::NotFound {
                    tracing::warn!("the montage scenes could not be tidied: {error}");
                }
            }
            tokio::time::sleep(TIDY_EVERY).await;
        }
    }
}

/// A file removed when it goes out of scope, however the work around it ended.
struct Removed(PathBuf);

impl Drop for Removed {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

fn name(scene: &Scene) -> String {
    let told = format!("1|{}|{}|{WIDTH}x{HEIGHT}|{SCENE_LENGTH}", scene.identity, scene.at_ms);
    hex::encode(&Sha256::digest(told.as_bytes())[..16])
}

/// Marks a kept scene as watched now; false when it is not there.
fn touch(file: &Path) -> bool {
    std::fs::File::options().append(true).open(file).is_ok_and(|file| {
        let _ = file.set_modified(SystemTime::now());
        true
    })
}

/// Removes the scenes last watched more than `age` before `now`, then the ones watched longest ago until the rest fit in
/// `bytes`.
fn tidy(folder: &Path, now: SystemTime, age: Duration, bytes: u64) -> io::Result<()> {
    let mut files: Vec<(PathBuf, SystemTime, u64)> = std::fs::read_dir(folder)?
        .filter_map(|entry| {
            let entry = entry.ok()?;
            let facts = entry.metadata().ok()?;
            facts.is_file().then(|| (entry.path(), facts.modified().unwrap_or(SystemTime::UNIX_EPOCH), facts.len()))
        })
        .collect();
    files.sort_by_key(|file| std::cmp::Reverse(file.1));
    let mut kept = 0;
    for (path, watched, size) in files {
        kept += size;
        if kept > bytes || now.duration_since(watched).is_ok_and(|unwatched| unwatched > age) {
            std::fs::remove_file(path)?;
        }
    }
    Ok(())
}

fn ffmpeg() -> Command {
    let mut command = Command::new("ffmpeg");
    command.args(["-hide_banner", "-nostdin", "-loglevel", "error", "-y"]);
    command
}

/// What ffmpeg is told to cut `scene`: from its moment, silent, filling a 16:9 frame at 24 pictures a second, HDR brought
/// to standard range after the picture is small.
fn cut_arguments(scene: &Scene) -> Vec<String> {
    let curve = match scene.light {
        Light::Standard => None,
        Light::Pq => Some("smpte2084"),
        Light::Hlg => Some("arib-std-b67"),
    };
    let tone = curve.map_or(String::new(), |curve| {
        format!(
            "zscale=tin={curve}:min=bt2020nc:pin=bt2020:rin=tv:t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,\
             tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,"
        )
    });
    let picture =
        format!("scale={WIDTH}:{HEIGHT}:force_original_aspect_ratio=increase:flags=bicubic,crop={WIDTH}:{HEIGHT},setsar=1,fps=24,{tone}format=yuv420p");
    let at = format!("{:.3}", scene.at_ms as f64 / 1000.0);
    let length = SCENE_LENGTH.to_string();
    ["-ss", &at, "-t", &length, "-i", &scene.input, "-map", "0:v:0", "-an", "-sn", "-dn", "-map_metadata", "-1", "-vf", &picture]
        .into_iter()
        .chain(["-c:v", "libx264", "-preset", "veryfast", "-crf", "24", "-profile:v", "high", "-threads", "2"])
        .chain(["-video_track_timescale", "12288"])
        .map(String::from)
        .collect()
}

async fn run(mut command: Command) -> Result<(), MontageError> {
    let work = command.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped()).kill_on_drop(true).output();
    match tokio::time::timeout(CUT_TIMEOUT, work).await {
        Err(_) => Err(MontageError::Failed("it took too long".into())),
        Ok(Err(error)) if error.kind() == io::ErrorKind::NotFound => Err(MontageError::NoTool),
        Ok(Err(error)) => Err(error.into()),
        Ok(Ok(output)) if output.status.success() => Ok(()),
        Ok(Ok(output)) => Err(MontageError::Failed(reason(&String::from_utf8_lossy(&output.stderr)))),
    }
}

/// The last line ffmpeg printed, without the token of an address it may quote.
fn reason(printed: &str) -> String {
    let line = printed.lines().rev().find(|line| !line.trim().is_empty()).unwrap_or("no reason given");
    line.split("X-Plex-Token=").next().unwrap_or_default().chars().take(200).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scene(input: &str, at_ms: u64) -> Scene {
        Scene { input: input.into(), identity: format!("{input}|1"), at_ms, light: Light::Standard }
    }

    #[test]
    fn scenes_past_their_age_or_the_size_go_and_the_newest_stay() {
        let folder = tempfile::tempdir().unwrap();
        let now = SystemTime::now();
        for (name, days) in [("old", 40), ("third", 3), ("second", 2), ("first", 1)] {
            let path = folder.path().join(name);
            std::fs::write(&path, [0; 100]).unwrap();
            std::fs::File::options().append(true).open(&path).unwrap().set_modified(now - Duration::from_secs(days * 86_400)).unwrap();
        }
        tidy(folder.path(), now, KEPT_FOR, 250).unwrap();
        let mut left: Vec<String> = std::fs::read_dir(folder.path()).unwrap().map(|entry| entry.unwrap().file_name().into_string().unwrap()).collect();
        left.sort();
        assert_eq!(left, ["first", "second"]);
    }

    #[test]
    fn a_scene_is_named_by_its_file_and_moment_not_its_address() {
        let one = scene("/films/a.mkv", 1_000);
        let elsewhere = Scene { input: "http://127.0.0.1/a?X-Plex-Token=x".into(), ..one.clone() };
        assert_eq!(name(&one), name(&elsewhere));
        assert_ne!(name(&one), name(&Scene { at_ms: 2_000, ..one.clone() }));
    }

    #[test]
    fn only_an_hdr_picture_is_toned_down() {
        let told = |light| cut_arguments(&Scene { light, ..scene("a", 0) }).join(" ");
        assert!(!told(Light::Standard).contains("tonemap"));
        assert!(told(Light::Pq).contains("tin=smpte2084") && told(Light::Hlg).contains("tin=arib-std-b67"));
    }

    #[test]
    fn a_failure_never_repeats_the_token() {
        assert_eq!(reason("x\nhttp://plex/library/parts/1?X-Plex-Token=secret: 404\n"), "http://plex/library/parts/1?");
    }

    #[tokio::test]
    async fn cuts_joins_and_keeps_scenes() {
        let folder = tempfile::tempdir().unwrap();
        let film = folder.path().join("film.mkv");
        let made = std::process::Command::new("ffmpeg")
            .args(["-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=s=320x240:r=25:d=12", "-c:v", "libx264", "-preset", "ultrafast"])
            .arg(&film)
            .status();
        if !made.is_ok_and(|status| status.success()) {
            return;
        }
        let montages = Montages::new(folder.path().join("kept"));
        let film = film.to_string_lossy();
        let first = montages.make(&[scene(&film, 1_000), scene(&film, 6_000)]).await.unwrap();
        assert_eq!(&first[4..8], b"ftyp");
        assert_eq!(std::fs::read_dir(&montages.folder).unwrap().count(), 2);
        std::fs::remove_file(&*film).unwrap();
        assert_eq!(montages.make(&[scene(&film, 6_000), scene(&film, 1_000)]).await.unwrap().len(), first.len());
        assert!(matches!(montages.make(&[scene(&film, 3_000)]).await, Err(MontageError::Failed(_))));
        assert_eq!(std::fs::read_dir(&montages.folder).unwrap().count(), 2);
    }
}
