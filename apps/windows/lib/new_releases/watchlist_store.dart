import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'models.dart';

class WatchlistStore {
  WatchlistStore(this.file);

  final File file;

  /// Bumped after an external save so open tabs can reload.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static WatchlistStore inDataDir(String dataDir) {
    final dir = Directory(p.join(dataDir, 'mods', 'new_releases'));
    return WatchlistStore(File(p.join(dir.path, 'watchlist.json')));
  }

  Future<List<WatchedArtist>> load() async {
    if (!await file.exists()) return [];
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return [];
      final list = raw['artists'];
      if (list is! List) return [];
      return [
        for (final item in list)
          if (item is Map)
            WatchedArtist.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> save(
    List<WatchedArtist> artists, {
    bool notify = true,
  }) async {
    await file.parent.create(recursive: true);
    final payload = {
      'version': 1,
      'artists': [for (final a in artists) a.toJson()],
    };
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    if (notify) revision.value++;
  }

  static String normalizeName(String name) => name.trim().toLowerCase();

  static WatchedArtist? findByName(List<WatchedArtist> artists, String name) {
    final key = normalizeName(name);
    if (key.isEmpty) return null;
    for (final a in artists) {
      if (normalizeName(a.name) == key) return a;
    }
    return null;
  }

  /// Insert or replace by normalized name.
  static List<WatchedArtist> upsert(
    List<WatchedArtist> artists,
    WatchedArtist entry,
  ) {
    final key = normalizeName(entry.name);
    final next = <WatchedArtist>[];
    var replaced = false;
    for (final a in artists) {
      if (normalizeName(a.name) == key) {
        next.add(entry);
        replaced = true;
      } else {
        next.add(a);
      }
    }
    if (!replaced) next.add(entry);
    return next;
  }
}
