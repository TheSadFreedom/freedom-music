import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../navigation/app_navigator.dart';
import '../services/library_service.dart';
import '../services/metadata_writer.dart';
import '../services/player_service.dart';
import '../theme/app_theme.dart';
import '../widgets/lyrics_view.dart';

/// Pick a new audio file and replace the track's file on disk.
Future<void> replaceTrackAudio(BuildContext context, Track track) async {
  dismissLyrics(context);
  context = navigatorContext(context);
  if (track.primaryPath == null) return;

  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg'],
    allowMultiple: false,
  );
  if (!context.mounted) return;
  if (result == null || result.files.isEmpty) return;
  final path = result.files.first.path;
  if (path == null || path.isEmpty) return;

  final library = context.read<LibraryService>();
  final player = context.read<PlayerService>();

  try {
    final oldKey = track.trackKey;
    final oldPaths = List<String>.from(track.filePaths);
    final updated = await library.replaceTrackAudioFile(track, path);
    await player.syncTrackAfterFileReplace(updated, oldTrackKey: oldKey);
    await MetadataWriter.deleteReplacedAudioFiles(
      oldPaths: oldPaths,
      keepPaths: updated.filePaths,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Файл заменён',
          style: GoogleFonts.figtree(fontWeight: FontWeight.w600),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTheme.inkLift,
        duration: const Duration(seconds: 2),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    await showReplaceAudioErrorDialog(context, e);
  }
}

/// Всплывающее окно с шагом, на котором сорвалась замена файла.
Future<void> showReplaceAudioErrorDialog(BuildContext context, Object error) {
  final title = error is ReplaceAudioException
      ? 'Ошибка: ${error.step}'
      : 'Ошибка замены файла';
  final body = error is ReplaceAudioException
      ? error.toString()
      : 'Не удалось заменить файл.\n\n$error';

  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: AppTheme.inkLift,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          title,
          style: GoogleFonts.syne(
            color: AppTheme.paper,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 320),
          child: SingleChildScrollView(
            child: SelectableText(
              body,
              style: GoogleFonts.figtree(
                color: AppTheme.paperMuted,
                fontSize: 14,
                height: 1.35,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'OK',
              style: GoogleFonts.figtree(
                color: AppTheme.lime,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      );
    },
  );
}
