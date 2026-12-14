use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use lofty::file::{AudioFile, TaggedFileExt};
use lofty::picture::PictureType;
use lofty::probe::Probe;
use lofty::tag::{Accessor, ItemKey};
use rayon::prelude::*;
use walkdir::WalkDir;

const AUDIO_EXTS: &[&str] = &["mp3", "flac", "m4a", "aac", "wav", "ogg"];

/// File entry from a recursive walk of the music folder.
#[derive(Clone, Debug)]
pub struct AudioFileEntry {
    pub path: String,
    pub mtime_ms: i64,
}

/// Tags read from one audio file. Cover bytes optional (first front cover).
#[derive(Clone, Debug)]
pub struct AudioTags {
    pub path: String,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub genre: Option<String>,
    pub producer: Option<String>,
    pub note: Option<String>,
    pub lyrics: Option<String>,
    pub year: Option<i32>,
    pub track_number: Option<u32>,
    pub track_total: Option<u32>,
    pub disc_number: Option<u32>,
    pub duration_ms: Option<i64>,
    pub cover_bytes: Option<Vec<u8>>,
    pub cover_mime: Option<String>,
}

/// List audio files under [music_dir] (recursive). Fast path for scan filtering.
pub fn list_audio_files(music_dir: String) -> Vec<AudioFileEntry> {
    let root = PathBuf::from(&music_dir);
    if !root.is_dir() {
        return Vec::new();
    }

    let mut out = Vec::new();
    for entry in WalkDir::new(&root)
        .follow_links(false)
        .into_iter()
        .filter_map(|e| e.ok())
    {
        if !entry.file_type().is_file() {
            continue;
        }
        let path = entry.path();
        if !is_audio(path) {
            continue;
        }
        let mtime_ms = mtime_millis(path).unwrap_or(0);
        out.push(AudioFileEntry {
            path: path.to_string_lossy().replace('/', "\\"),
            mtime_ms,
        });
    }
    out
}

/// Read tags for many paths in parallel. Failed reads are omitted.
pub fn read_audio_tags_many(paths: Vec<String>) -> Vec<AudioTags> {
    paths
        .into_par_iter()
        .filter_map(|path| read_audio_tags(path))
        .collect()
}

/// Read tags for a single audio file.
pub fn read_audio_tags(path: String) -> Option<AudioTags> {
    let path_buf = PathBuf::from(&path);
    if !path_buf.is_file() {
        return None;
    }

    let tagged = Probe::open(&path_buf).ok()?.read().ok()?;
    let properties = tagged.properties();
    let duration_ms = properties.duration().as_millis().try_into().ok();

    let tag = tagged
        .primary_tag()
        .or_else(|| tagged.first_tag());

    let mut title = None;
    let mut artist = None;
    let mut album = None;
    let mut album_artist = None;
    let mut genre = None;
    let mut producer = None;
    let mut note = None;
    let mut lyrics = None;
    let mut year = None;
    let mut track_number = None;
    let mut track_total = None;
    let mut disc_number = None;
    let mut cover_bytes = None;
    let mut cover_mime = None;

    if let Some(tag) = tag {
        title = tag.title().map(|s| s.to_string());
        artist = tag.artist().map(|s| s.to_string());
        album = tag.album().map(|s| s.to_string());
        genre = tag.genre().map(|s| s.to_string());
        year = tag.year().map(|y| y as i32);
        track_number = tag.track();
        track_total = tag.track_total();
        disc_number = tag.disk();

        album_artist = tag
            .get_string(&ItemKey::AlbumArtist)
            .map(|s| s.to_string());
        producer = tag
            .get_string(&ItemKey::Producer)
            .or_else(|| tag.get_string(&ItemKey::Conductor))
            .map(|s| s.to_string());
        note = tag
            .get_string(&ItemKey::Comment)
            .map(|s| s.to_string());
        lyrics = tag
            .get_string(&ItemKey::Lyrics)
            .map(|s| s.to_string());

        if let Some(pic) = tag
            .pictures()
            .iter()
            .find(|p| p.pic_type() == PictureType::CoverFront)
            .or_else(|| tag.pictures().first())
        {
            let data = pic.data();
            if !data.is_empty() {
                cover_bytes = Some(data.to_vec());
                cover_mime = pic.mime_type().map(|m| m.to_string());
            }
        }
    }

    // Fallback title from filename when tag is empty.
    if title.as_ref().map(|t| t.trim().is_empty()).unwrap_or(true) {
        title = path_buf
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned());
    }

    Some(AudioTags {
        path: path_buf.to_string_lossy().replace('/', "\\"),
        title,
        artist,
        album,
        album_artist,
        genre,
        producer,
        note,
        lyrics,
        year,
        track_number,
        track_total,
        disc_number,
        duration_ms,
        cover_bytes,
        cover_mime,
    })
}

fn is_audio(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|ext| AUDIO_EXTS.iter().any(|a| ext.eq_ignore_ascii_case(a)))
        .unwrap_or(false)
}

fn mtime_millis(path: &Path) -> Option<i64> {
    let meta = fs::metadata(path).ok()?;
    let modified = meta.modified().ok()?;
    let duration = modified.duration_since(UNIX_EPOCH).ok()?;
    Some(duration.as_millis() as i64)
}

/// Epoch millis for “now” (unused helper for future cancel tokens).
#[allow(dead_code)]
fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}
