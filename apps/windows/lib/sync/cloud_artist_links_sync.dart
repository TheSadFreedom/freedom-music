import 'dart:convert';
import 'dart:typed_data';

import '../new_releases/models.dart';
import '../new_releases/watchlist_store.dart';
import 'cloud_sync_client.dart';

typedef ArtistLinksSyncProgress = void Function(String message);

class ArtistLinksSyncResult {
  const ArtistLinksSyncResult({
    this.uploaded = false,
    this.downloaded = false,
    this.localChanged = false,
    this.mergedCount = 0,
  });

  final bool uploaded;
  final bool downloaded;
  final bool localChanged;
  final int mergedCount;
}

/// Shared Yandex snapshot of artist streaming links + tracked flag.
class CloudArtistLinksSync {
  CloudArtistLinksSync({required this.store});

  final WatchlistStore store;

  static const _timeout = Duration(seconds: 90);

  Future<ArtistLinksSyncResult> run(
    CloudSyncClient cloud, {
    ArtistLinksSyncProgress? onProgress,
  }) async {
    void progress(String msg) => onProgress?.call(msg);

    progress('Ссылки артистов…');
    final local = await store.load();
    final remote = await _download(cloud);
    final downloaded = remote != null;

    final mergedEntries = _mergeEntries(
      local: [for (final a in local) _LinkEntry.fromWatched(a)],
      remote: remote?.entries ?? const [],
    );
    final mergedArtists = _applyToWatchlist(local, mergedEntries);
    final localChanged = !_sameLinkState(local, mergedArtists);
    if (localChanged) {
      await store.save(mergedArtists);
    }

    final payload = _Snapshot(
      updatedAt: DateTime.now().toUtc(),
      entries: mergedEntries,
    );
    final remoteChanged =
        remote == null || !_sameSnapshot(remote, payload);
    if (remoteChanged) {
      progress('Выгрузка ссылок артистов…');
      await cloud.uploadBytes(
        relativePath: CloudSyncClient.artistLinksName,
        bytes: Uint8List.fromList(
          utf8.encode(const JsonEncoder.withIndent('  ').convert(payload.toJson())),
        ),
      );
    }

    return ArtistLinksSyncResult(
      uploaded: remoteChanged,
      downloaded: downloaded,
      localChanged: localChanged,
      mergedCount: mergedEntries.length,
    );
  }

  Future<_Snapshot?> _download(CloudSyncClient cloud) async {
    try {
      final text = await cloud
          .downloadText('app:/${CloudSyncClient.artistLinksName}')
          .timeout(_timeout);
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return _Snapshot.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static List<_LinkEntry> _mergeEntries({
    required List<_LinkEntry> local,
    required List<_LinkEntry> remote,
  }) {
    final byKey = <String, _LinkEntry>{};
    void put(_LinkEntry entry) {
      final key = WatchlistStore.normalizeName(entry.name);
      if (key.isEmpty) return;
      // Keep tombstones (cleared links) when they have a stamp.
      if (!entry.hasContent && entry.updatedAtMs <= 0) return;
      final prev = byKey[key];
      if (prev == null || entry.updatedAtMs >= prev.updatedAtMs) {
        byKey[key] = entry;
      }
    }

    for (final e in local) {
      put(e);
    }
    for (final e in remote) {
      put(e);
    }

    final out = byKey.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  static List<WatchedArtist> _applyToWatchlist(
    List<WatchedArtist> local,
    List<_LinkEntry> merged,
  ) {
    final byKey = <String, WatchedArtist>{
      for (final a in local) WatchlistStore.normalizeName(a.name): a,
    };
    final used = <String>{};
    final next = <WatchedArtist>[];

    for (final entry in merged) {
      final key = WatchlistStore.normalizeName(entry.name);
      used.add(key);
      final existing = byKey[key];
      if (existing == null) {
        if (!entry.hasContent) continue;
        next.add(
          WatchedArtist.linksOnly(
            name: entry.name,
            yandexUrl: entry.yandexUrl,
            spotifyUrl: entry.spotifyUrl,
            youtubeMusicUrl: entry.youtubeMusicUrl,
            tracked: entry.tracked,
            linksUpdatedAtMs: entry.updatedAtMs,
          ),
        );
        continue;
      }
      next.add(
        existing.copyWith(
          yandexUrl: entry.yandexUrl,
          clearYandexUrl: entry.yandexUrl == null,
          spotifyUrl: entry.spotifyUrl,
          clearSpotifyUrl: entry.spotifyUrl == null,
          youtubeMusicUrl: entry.youtubeMusicUrl,
          clearYoutubeMusicUrl: entry.youtubeMusicUrl == null,
          tracked: entry.tracked,
          linksUpdatedAtMs: entry.updatedAtMs,
        ),
      );
    }

    // Keep local-only rows that were never stamped for sync.
    for (final a in local) {
      final key = WatchlistStore.normalizeName(a.name);
      if (used.contains(key)) continue;
      next.add(a);
    }

    next.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return next;
  }

  static bool _sameLinkState(List<WatchedArtist> a, List<WatchedArtist> b) {
    if (a.length != b.length) return false;
    final mapB = <String, WatchedArtist>{
      for (final x in b) WatchlistStore.normalizeName(x.name): x,
    };
    for (final left in a) {
      final right = mapB[WatchlistStore.normalizeName(left.name)];
      if (right == null) return false;
      if (left.yandexUrl != right.yandexUrl) return false;
      if (left.spotifyUrl != right.spotifyUrl) return false;
      if (left.youtubeMusicUrl != right.youtubeMusicUrl) return false;
      if (left.tracked != right.tracked) return false;
      if (left.linksUpdatedAtMs != right.linksUpdatedAtMs) return false;
    }
    return true;
  }

  static bool _sameSnapshot(_Snapshot a, _Snapshot b) {
    if (a.entries.length != b.entries.length) return false;
    final mapB = <String, _LinkEntry>{
      for (final e in b.entries) WatchlistStore.normalizeName(e.name): e,
    };
    for (final left in a.entries) {
      final right = mapB[WatchlistStore.normalizeName(left.name)];
      if (right == null) return false;
      if (left.yandexUrl != right.yandexUrl) return false;
      if (left.spotifyUrl != right.spotifyUrl) return false;
      if (left.youtubeMusicUrl != right.youtubeMusicUrl) return false;
      if (left.tracked != right.tracked) return false;
      if (left.updatedAtMs != right.updatedAtMs) return false;
    }
    return true;
  }
}

class _Snapshot {
  const _Snapshot({required this.updatedAt, required this.entries});

  final DateTime updatedAt;
  final List<_LinkEntry> entries;

  Map<String, Object?> toJson() => {
    'version': 1,
    'updatedAt': updatedAt.toIso8601String(),
    'artists': [for (final e in entries) e.toJson()],
  };

  factory _Snapshot.fromJson(Map<String, dynamic> json) {
    DateTime updatedAt;
    try {
      updatedAt = DateTime.parse('${json['updatedAt'] ?? ''}').toUtc();
    } catch (_) {
      updatedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }
    final raw = json['artists'];
    final entries = <_LinkEntry>[];
    if (raw is List) {
      for (final item in raw) {
        final parsed = _LinkEntry.tryParse(item);
        if (parsed != null) entries.add(parsed);
      }
    }
    return _Snapshot(updatedAt: updatedAt, entries: entries);
  }
}

class _LinkEntry {
  const _LinkEntry({
    required this.name,
    this.yandexUrl,
    this.spotifyUrl,
    this.youtubeMusicUrl,
    required this.tracked,
    required this.updatedAtMs,
  });

  final String name;
  final String? yandexUrl;
  final String? spotifyUrl;
  final String? youtubeMusicUrl;
  final bool tracked;
  final int updatedAtMs;

  bool get hasContent =>
      tracked ||
      (yandexUrl != null && yandexUrl!.isNotEmpty) ||
      (spotifyUrl != null && spotifyUrl!.isNotEmpty) ||
      (youtubeMusicUrl != null && youtubeMusicUrl!.isNotEmpty);

  Map<String, Object?> toJson() => {
    'name': name,
    if (yandexUrl != null) 'yandexUrl': yandexUrl,
    if (spotifyUrl != null) 'spotifyUrl': spotifyUrl,
    if (youtubeMusicUrl != null) 'youtubeMusicUrl': youtubeMusicUrl,
    'tracked': tracked,
    'updatedAtMs': updatedAtMs,
  };

  static _LinkEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final name = '${map['name'] ?? ''}'.trim();
    if (name.isEmpty) return null;
    String? nullable(Object? v) {
      final t = '$v'.trim();
      return t.isEmpty || t == 'null' ? null : t;
    }

    final updated = map['updatedAtMs'] is int
        ? map['updatedAtMs'] as int
        : int.tryParse('${map['updatedAtMs']}') ?? 0;
    final trackedRaw = map['tracked'];
    final tracked = trackedRaw is bool
        ? trackedRaw
        : '$trackedRaw'.toLowerCase() == 'true';
    return _LinkEntry(
      name: name,
      yandexUrl: nullable(map['yandexUrl']),
      spotifyUrl: nullable(map['spotifyUrl']),
      youtubeMusicUrl: nullable(map['youtubeMusicUrl']),
      tracked: tracked,
      updatedAtMs: updated,
    );
  }

  factory _LinkEntry.fromWatched(WatchedArtist a) {
    final stamp = a.linksUpdatedAtMs > 0
        ? a.linksUpdatedAtMs
        : (a.fetchedAtMs > 0
              ? a.fetchedAtMs
              : DateTime.now().toUtc().millisecondsSinceEpoch);
    return _LinkEntry(
      name: a.name,
      yandexUrl: a.yandexUrl,
      spotifyUrl: a.spotifyUrl,
      youtubeMusicUrl: a.youtubeMusicUrl,
      tracked: a.tracked,
      updatedAtMs: stamp,
    );
  }
}
