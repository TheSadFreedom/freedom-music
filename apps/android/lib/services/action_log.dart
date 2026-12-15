import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/app_paths.dart';

/// Append-only audit log of user/library actions under `data/logs/`.
class ActionLog {
  ActionLog._(this._logsDir);

  static ActionLog? _instance;
  static ActionLog get instance {
    final i = _instance;
    if (i == null) {
      throw StateError('ActionLog.init не вызван');
    }
    return i;
  }

  static bool get isReady => _instance != null;

  /// Safe no-op until [init]; after init forwards to [instance].
  static void record(
    String action, {
    String? subject,
    String? detail,
    Object? error,
  }) {
    final i = _instance;
    if (i == null) return;
    i._enqueue(action, subject: subject, detail: detail, error: error);
  }

  static const retentionDays = 14;
  static final _fileDateRe = RegExp(r'^actions-(\d{4}-\d{2}-\d{2})\.log$');

  final String _logsDir;
  final List<String> _queue = [];
  bool _flushing = false;
  String? _openDate;
  IOSink? _sink;

  static Future<ActionLog> init(AppPaths paths) async {
    final dir = Directory(p.join(paths.dataDir, 'logs'));
    await dir.create(recursive: true);
    final log = ActionLog._(dir.path);
    _instance = log;
    await log._purgeOld();
    return log;
  }

  void _enqueue(
    String action, {
    String? subject,
    String? detail,
    Object? error,
  }) {
    final parts = <String>[DateTime.now().toUtc().toIso8601String(), action];
    if (subject != null && subject.isNotEmpty) parts.add(subject);
    if (detail != null && detail.isNotEmpty) parts.add(detail);
    if (error != null) {
      parts.add('error: ${_oneLine(error)}');
    } else {
      parts.add('ok');
    }
    _queue.add(parts.join(' | '));
    unawaited(_flush());
  }

  Future<void> _flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (_queue.isNotEmpty) {
        final line = _queue.removeAt(0);
        try {
          await _ensureSink();
          _sink!.writeln(line);
          await _sink!.flush();
        } catch (e) {
          debugPrint('ActionLog write: $e');
        }
      }
    } finally {
      _flushing = false;
      if (_queue.isNotEmpty) unawaited(_flush());
    }
  }

  Future<void> _ensureSink() async {
    final today = _dateStamp(DateTime.now().toUtc());
    if (_sink != null && _openDate == today) return;
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    if (_openDate != null && _openDate != today) {
      await _purgeOld();
    }
    _openDate = today;
    final file = File(p.join(_logsDir, 'actions-$today.log'));
    _sink = file.openWrite(mode: FileMode.append);
  }

  Future<void> _purgeOld() async {
    final cutoff = DateTime.now().toUtc().subtract(
      const Duration(days: retentionDays),
    );
    final cutoffStamp = _dateStamp(cutoff);
    try {
      final dir = Directory(_logsDir);
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final m = _fileDateRe.firstMatch(name);
        if (m == null) {
          try {
            await entity.delete();
          } catch (e) {
            debugPrint('ActionLog purge junk $name: $e');
          }
          continue;
        }
        final stamp = m.group(1)!;
        if (stamp.compareTo(cutoffStamp) < 0) {
          try {
            await entity.delete();
          } catch (e) {
            debugPrint('ActionLog purge $name: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('ActionLog purge: $e');
    }
  }

  static String _dateStamp(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String _oneLine(Object error) {
    return error.toString().replaceAll('\n', ' ').trim();
  }
}
