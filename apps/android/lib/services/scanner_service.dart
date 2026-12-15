import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/app_paths.dart';
import '../data/database.dart';
import '../data/track_key.dart';
import '../models/track.dart';
import '../src/rust/api/scan.dart' as rust_scan;
import 'metadata_writer.dart';

class ScanProgress {
  const ScanProgress({
    required this.processed,
    required this.total,
    required this.added,
    required this.updated,
    required this.skipped,
    this.currentFile,
  });

  final int processed;
  final int total;
  final int added;
  final int updated;
  final int skipped;
  final String? currentFile;

  double get ratio => total == 0 ? 0 : processed / total;
}

class ScanResult {
  const ScanResult({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.removed,
    required this.totalFiles,
    this.addedTracks = const [],
    this.cancelled = false,
  });

  final int added;
  final int updated;
  final int skipped;
  final int removed;
  final int totalFiles;

  /// Newly indexed tracks (candidates for online metadata fill).
  final List<Track> addedTracks;
  final bool cancelled;
}

class ScannerService {
  ScannerService({
    required AppPaths paths,
    required AppDatabase db,
  }) : _paths = paths,
       _db = db;

  final AppPaths _paths;
  final AppDatabase _db;

  bool _cancelRequested = false;

  /// Batch size for parallel Rust tag reads (keeps cancel responsive).
  static const _tagBatchSize = 48;

  void requestCancel() => _cancelRequested = true;

  Future<ScanResult> scan({
    void Function(ScanProgress progress)? onProgress,
    bool force = false,
    bool newOnly = false,
  }) async {
    _cancelRequested = false;
    await _paths.ensureDirectories();

    if (!_paths.hasMusicDir) {
      return const ScanResult(
        added: 0,
        updated: 0,
        skipped: 0,
        removed: 0,
        totalFiles: 0,
      );
    }

    final musicRoot = Directory(_paths.musicDir);
    if (!await musicRoot.exists()) {
      return const ScanResult(
        added: 0,
        updated: 0,
        skipped: 0,
        removed: 0,
        totalFiles: 0,
      );
    }

    // Fast recursive walk in Rust (in-process).
    final listed = await rust_scan.listAudioFiles(musicDir: _paths.musicDir);
    final existingMtimes = await _db.getFileMtimes();
    final seenPaths = <String>{};

    var added = 0;
    var updated = 0;
    var skipped = 0;
    var processed = 0;
    final addedTracks = <Track>[];
    var cancelled = false;

    final pending = <({String path, int mtimeMs})>[];

    for (final entry in listed) {
      if (_cancelRequested) {
        cancelled = true;
        break;
      }

      final filePath = p.normalize(entry.path);
      seenPaths.add(filePath);
      final mtimeMs = entry.mtimeMs.toInt();
      final prev = existingMtimes[filePath];

      processed++;
      onProgress?.call(
        ScanProgress(
          processed: processed,
          total: listed.length,
          added: added,
          updated: updated,
          skipped: skipped,
          currentFile: p.basename(filePath),
        ),
      );

      // New-only walk leaves files that are already in the library alone.
      if (!force && newOnly && prev != null) {
        skipped++;
        continue;
      }

      if (!force && prev != null && prev == mtimeMs) {
        skipped++;
        continue;
      }

      pending.add((path: filePath, mtimeMs: mtimeMs));
    }

    if (!cancelled) {
      for (var i = 0; i < pending.length; i += _tagBatchSize) {
        if (_cancelRequested) {
          cancelled = true;
          break;
        }
        final end = (i + _tagBatchSize).clamp(0, pending.length);
        final batch = pending.sublist(i, end);
        final mtimeByPath = {
          for (final item in batch) item.path: item.mtimeMs,
        };

        final tags = await rust_scan.readAudioTagsMany(
          paths: [for (final item in batch) item.path],
        );
        final byPath = <String, rust_scan.AudioTags>{
          for (final tag in tags) p.normalize(tag.path): tag,
        };

        for (final item in batch) {
          if (_cancelRequested) {
            cancelled = true;
            break;
          }

          final tag = byPath[item.path];
          Track? track;
          if (tag != null) {
            track = await _trackFromRustTags(tag);
          } else {
            // Fallback to Dart reader if Rust skipped the file.
            track = await _readTrack(File(item.path));
          }
          if (track == null) {
            skipped++;
            continue;
          }

          final mtimeMs = mtimeByPath[item.path] ?? item.mtimeMs;
          final prev = existingMtimes[item.path];
          await _db.upsertTrackFile(
            track: track,
            filePath: item.path,
            mtimeMs: mtimeMs,
          );

          if (prev == null) {
            added++;
            addedTracks.add(track);
          } else {
            updated++;
          }

          onProgress?.call(
            ScanProgress(
              processed: processed,
              total: listed.length,
              added: added,
              updated: updated,
              skipped: skipped,
              currentFile: p.basename(item.path),
            ),
          );
        }
        if (cancelled) break;
      }
    }

    // Never prune missing files if cancelled — scan was incomplete.
    var actuallyRemoved = 0;
    if (!cancelled && !(newOnly && !force)) {
      actuallyRemoved = existingMtimes.keys
          .toSet()
          .difference(seenPaths)
          .length;
      await _db.removeMissingFiles(seenPaths);
    }

    return ScanResult(
      added: added,
      updated: updated,
      skipped: skipped,
      removed: actuallyRemoved,
      totalFiles: listed.length,
      addedTracks: addedTracks,
      cancelled: cancelled,
    );
  }

  Future<Track> _trackFromRustTags(rust_scan.AudioTags tag) async {
    final titleRaw = tag.title?.trim();
    final title = isBlankMeta(titleRaw)
        ? p.basenameWithoutExtension(tag.path)
        : titleRaw!;
    final artist = storedArtists(tag.artist);
    final rawAlbum = tag.album?.trim();
    final album = isBlankMeta(rawAlbum) ? 'Unknown' : rawAlbum!;
    final genreRaw = tag.genre
            ?.split(RegExp(r'[,;|/]'))
            .map((g) => g.trim())
            .where((g) => !isBlankMeta(g))
            .join(', ') ??
        '';
    final genre = genreRaw.isEmpty ? 'Unknown' : genreRaw;
    final albumArtist = storedPeople(tag.albumArtist);
    final producer = storedPeople(tag.producer);
    final noteRaw = tag.note?.trim();
    final note = isBlankMeta(noteRaw) ? null : noteRaw;
    final lyrics = tag.lyrics?.trim();
    final durationMs = tag.durationMs?.toInt();

    final trackKey = buildTrackKey(
      artist: artist,
      title: title,
      note: note,
    );

    String? coverPath;
    final bytes = tag.coverBytes;
    if (bytes != null && bytes.isNotEmpty) {
      coverPath = await _saveCoverBytes(trackKey, bytes, tag.coverMime);
    }

    return Track(
      trackKey: trackKey,
      title: title,
      artist: artist,
      album: album,
      genre: genre,
      albumArtist: albumArtist,
      producer: producer,
      note: note,
      lyrics: (lyrics == null || lyrics.isEmpty) ? null : lyrics,
      year: tag.year,
      trackNumber: tag.trackNumber,
      trackTotal: tag.trackTotal,
      discNumber: tag.discNumber,
      durationMs: durationMs,
      coverPath: coverPath,
      filePaths: [tag.path],
    );
  }

  /// Previous merges rewrote the index artist to the card name.
  /// Read the file tag back so tracks show the original name again.
  Future<int> restoreOriginalArtistTags() async {
    final aliases = await _db.getArtistAliases();
    if (aliases.isEmpty) return 0;
    final targets = {for (final a in aliases) normalizeTag(a.toDisplay)};
    final tracks = await _db.getAllTracks(includeTrashed: true);
    var changed = 0;

    for (final track in tracks) {
      final names = [...track.artists, ...splitArtists(track.albumArtist)];
      if (!names.any((n) => targets.contains(normalizeTag(n)))) continue;
      final path = track.primaryPath;
      if (path == null || !File(path).existsSync()) continue;
      try {
        final meta = readMetadata(File(path), getImage: false);
        final artist = storedArtists(meta.artist);
        final albumArtist = storedPeople(meta.albumArtist);
        if (artist == track.artist && albumArtist == track.albumArtist) {
          continue;
        }
        final updated = track.copyWith(
          trackKey: buildTrackKey(
            artist: artist,
            title: track.title,
            note: track.note,
          ),
          artist: artist,
          albumArtist: albumArtist,
        );
        await _db.applyMetadataEdit(
          oldTrackKey: track.trackKey,
          updated: updated,
        );
        changed++;
      } catch (e) {
        debugPrint('restore artist tag failed for $path: $e');
      }
    }
    return changed;
  }

  Future<Track?> _readTrack(File file) async {
    try {
      final meta = readMetadata(file, getImage: true);
      final title = _pickTitle(meta, file.path);
      // MP3: package prefers TPE2 as artist and leaves albumArtist null —
      // read lead performer / album artist from the raw tag when needed.
      final artist = storedArtists(
        readFileLeadArtist(file.path) ?? meta.artist,
      );
      final rawAlbum = meta.album?.trim();
      final album = isBlankMeta(rawAlbum) ? 'Unknown' : rawAlbum!;
      final genreRaw = meta.genres.isNotEmpty
          ? meta.genres
                .map((g) => g.trim())
                .where((g) => !isBlankMeta(g))
                .join(', ')
          : '';
      final genre = genreRaw.isEmpty ? 'Unknown' : genreRaw;
      final albumArtist = storedPeople(meta.albumArtist) ??
          readFileAlbumArtist(file.path);
      final producer = readFileProducer(file.path);
      final note = readFileNote(file.path);
      final lyrics = meta.lyrics?.trim();
      final durationMs = meta.duration?.inMilliseconds;
      final year = meta.year?.year;
      final trackNumber = meta.trackNumber;
      final trackTotal = meta.trackTotal;
      final discNumber = meta.discNumber;

      final trackKey = buildTrackKey(
        artist: artist,
        title: title,
        note: note,
      );

      String? coverPath;
      final pictures = meta.pictures;
      if (pictures.isNotEmpty) {
        coverPath = await _saveCover(trackKey, pictures.first);
      }

      return Track(
        trackKey: trackKey,
        title: title,
        artist: artist,
        album: album,
        genre: genre.isEmpty ? 'Unknown' : genre,
        albumArtist: albumArtist,
        producer: producer,
        note: note,
        lyrics: (lyrics == null || lyrics.isEmpty) ? null : lyrics,
        year: year,
        trackNumber: trackNumber,
        trackTotal: trackTotal,
        discNumber: discNumber,
        durationMs: durationMs,
        coverPath: coverPath,
        filePaths: [file.path],
      );
    } catch (_) {
      // Fallback: filename-only track so library still shows something.
      final title = p.basenameWithoutExtension(file.path);
      final trackKey = buildTrackKey(
        artist: 'Unknown',
        title: title,
      );
      return Track(
        trackKey: trackKey,
        title: title,
        artist: 'Unknown',
        album: 'Unknown',
        genre: 'Unknown',
        filePaths: [file.path],
      );
    }
  }

  /// Re-read every indexed file and rebind `track_key` (splits wrongly merged
  /// files after identity rules change).
  Future<int> rebindFileIdentities() async {
    final mtimes = await _db.getFileMtimes();
    var rebound = 0;
    for (final entry in mtimes.entries) {
      final path = entry.key;
      final file = File(path);
      if (!await file.exists()) continue;
      final track = await _readTrack(file);
      if (track == null) continue;
      await _db.upsertTrackFile(
        track: track,
        filePath: path,
        mtimeMs: entry.value,
      );
      rebound++;
    }
    await _db.deleteTracksWithoutFiles();
    return rebound;
  }

  Future<String?> _saveCoverBytes(
    String trackKey,
    Uint8List bytes,
    String? mime,
  ) async {
    try {
      if (bytes.isEmpty) return null;
      final ext = switch (mime?.toLowerCase()) {
        'image/png' || 'png' => '.png',
        'image/webp' || 'webp' => '.webp',
        _ => '.jpg',
      };
      final out = File(p.join(_paths.coversDir, '$trackKey$ext'));
      if (!await out.exists()) {
        await out.writeAsBytes(bytes, flush: true);
      }
      return out.path;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _saveCover(String trackKey, Picture picture) async {
    try {
      final bytes = picture.bytes;
      if (bytes.isEmpty) return null;
      final ext = switch (picture.mimetype) {
        'image/png' => '.png',
        'image/webp' => '.webp',
        _ => '.jpg',
      };
      final out = File(p.join(_paths.coversDir, '$trackKey$ext'));
      if (!await out.exists()) {
        await out.writeAsBytes(bytes, flush: true);
      }
      return out.path;
    } catch (_) {
      return null;
    }
  }

  String _pickTitle(AudioMetadata meta, String filePath) {
    final t = meta.title?.trim();
    if (!isBlankMeta(t)) return t!;
    return p.basenameWithoutExtension(filePath);
  }
}
