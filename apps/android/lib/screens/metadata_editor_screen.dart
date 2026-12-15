import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../data/track_key.dart';
import '../navigation/app_navigator.dart';
import '../models/track.dart';
import '../services/library_service.dart';
import '../services/metadata_writer.dart';
import '../services/player_service.dart';
import '../theme/app_theme.dart';
import '../utils/breakpoints.dart';
import '../utils/image_pick.dart';
import '../widgets/ambient_backdrop.dart';
import '../widgets/lyrics_view.dart';

const _kYellow = Color(0xFFFFDB4D);
const _kCard = Color(0xFF141414);
const _kChip = Color(0xFF2A2A2A);
const _kIcon = Color(0xFFE8E4DC);
const _kMuted = Color(0xFF8E8A82);
const _kContentMaxWidth = 820.0;

Future<bool> openMetadataEditor(BuildContext context, Track track) async {
  dismissLyrics(context);
  final result =
      await Navigator.of(
        navigatorContext(context),
        rootNavigator: true,
      ).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => MetadataEditorScreen(track: track),
        ),
      );
  return result ?? false;
}

class MetadataEditorScreen extends StatefulWidget {
  const MetadataEditorScreen({
    super.key,
    required this.track,
    this.embedded = false,
    this.onClosed,
  });

  final Track track;

  /// Панель поверх полного плеера (как текст / EQ / очередь).
  final bool embedded;

  /// Вместо [Navigator.pop], когда [embedded] == true.
  final ValueChanged<bool>? onClosed;

  @override
  State<MetadataEditorScreen> createState() => _MetadataEditorScreenState();
}

class _MetadataEditorScreenState extends State<MetadataEditorScreen> {
  late Track _track;
  late final TextEditingController _title;
  late final TextEditingController _note;
  late final TextEditingController _artist;
  late final TextEditingController _album;
  late final TextEditingController _albumArtist;
  late final TextEditingController _producer;
  late final TextEditingController _genre;
  late final TextEditingController _year;
  late final TextEditingController _trackNumber;
  late final TextEditingController _trackTotal;
  late final TextEditingController _discNumber;
  late final TextEditingController _lyrics;
  final _formKey = GlobalKey<FormState>();
  bool _saving = false;
  bool _replacing = false;
  bool _verified = false;
  String? _error;

  Uint8List? _newCoverBytes;
  String? _newCoverMime;
  bool _removeCover = false;

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _verified = _track.verified;
    final t = _track;
    _title = TextEditingController(text: metaFieldText(t.title));
    _note = TextEditingController(text: metaFieldText(t.note));
    _artist = TextEditingController(
      text: metaFieldText(storedArtists(t.artist)),
    );
    _album = TextEditingController(text: metaFieldText(t.album));
    _albumArtist = TextEditingController(
      text: metaFieldText(storedPeople(t.albumArtist)),
    );
    final storedProducer = metaFieldText(t.producer);
    final path = t.primaryPath;
    final fileProducer = storedProducer.isNotEmpty
        ? storedProducer
        : (path == null ? '' : metaFieldText(readFileProducer(path)));
    _producer = TextEditingController(text: fileProducer);
    _genre = TextEditingController(text: metaFieldText(t.genre));
    final y = t.year;
    _year = TextEditingController(
      text: (y == null || y == 0) ? '' : y.toString(),
    );
    _trackNumber = TextEditingController(
      text: (t.trackNumber == null || t.trackNumber! < 1)
          ? ''
          : t.trackNumber.toString(),
    );
    _trackTotal = TextEditingController(
      text: (t.trackTotal == null || t.trackTotal! < 1)
          ? ''
          : t.trackTotal.toString(),
    );
    _discNumber = TextEditingController(
      text: (t.discNumber == null || t.discNumber! < 1)
          ? ''
          : t.discNumber.toString(),
    );
    _lyrics = TextEditingController(text: t.lyrics ?? '');
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _artist.dispose();
    _album.dispose();
    _albumArtist.dispose();
    _producer.dispose();
    _genre.dispose();
    _year.dispose();
    _trackNumber.dispose();
    _trackTotal.dispose();
    _discNumber.dispose();
    _lyrics.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    if (_saving || _replacing) return;
    final picked = await pickImage();
    if (picked == null || !mounted) return;
    setState(() {
      _newCoverBytes = picked.bytes;
      _newCoverMime = picked.mime;
      _removeCover = false;
    });
  }

  Future<void> _pasteCover() async {
    if (_saving || _replacing) return;
    final picked = await pasteImageFromClipboard();
    if (!mounted) return;
    if (picked == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('В буфере нет изображения')),
      );
      return;
    }
    setState(() {
      _newCoverBytes = picked.bytes;
      _newCoverMime = picked.mime;
      _removeCover = false;
    });
  }

  void _clearCover() {
    if (_saving || _replacing) return;
    setState(() {
      _newCoverBytes = null;
      _newCoverMime = null;
      _removeCover = true;
    });
  }

  Future<void> _replaceFile() async {
    if (_saving || _replacing || _track.primaryPath == null) return;
    final library = context.read<LibraryService>();
    final player = context.read<PlayerService>();
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg'],
      allowMultiple: false,
    );
    if (!mounted) return;
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null || path.isEmpty) return;

    setState(() {
      _replacing = true;
      _error = null;
    });
    try {
      final oldKey = _track.trackKey;
      final oldPaths = List<String>.from(_track.filePaths);
      final updated = await library.replaceTrackAudioFile(_track, path);
      await player.syncTrackAfterFileReplace(updated, oldTrackKey: oldKey);
      await MetadataWriter.deleteReplacedAudioFiles(
        oldPaths: oldPaths,
        keepPaths: updated.filePaths,
      );
      if (!mounted) return;
      setState(() {
        _track = updated;
        _replacing = false;
      });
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
      if (!mounted) return;
      setState(() {
        _replacing = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    final yearText = _year.text.trim();
    final year = yearText.isEmpty ? null : int.tryParse(yearText);
    int? parsePos(String raw) {
      final t = raw.trim();
      if (t.isEmpty) return null;
      return int.tryParse(t);
    }

    final draft = MetadataDraft(
      title: _title.text,
      note: _note.text,
      artist: _artist.text,
      album: _album.text,
      albumArtist: _albumArtist.text,
      producer: _producer.text,
      genre: _genre.text,
      year: year,
      trackNumber: parsePos(_trackNumber.text),
      trackTotal: parsePos(_trackTotal.text),
      discNumber: parsePos(_discNumber.text),
      lyrics: _lyrics.text,
      verified: _verified,
      coverBytes: _newCoverBytes,
      coverMime: _newCoverMime,
      removeCover: _removeCover,
    );

    try {
      final library = context.read<LibraryService>();
      final player = context.read<PlayerService>();
      final oldKey = _track.trackKey;
      final paths = List<String>.from(_track.filePaths);
      final updated = await player.whileAudioUnlocked(
        paths,
        () => library.saveTrackMetadata(_track, draft),
        beforeRelock: (track) =>
            player.syncTrack(track, oldTrackKey: oldKey),
      );
      if (!mounted) return;
      _track = updated;
      _close(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  void _close(bool saved) {
    if (widget.embedded) {
      widget.onClosed?.call(saved);
      return;
    }
    Navigator.of(context).pop(saved);
  }

  Future<void> _copyName() async {
    final artist = _artist.text.trim();
    final title = _title.text.trim();
    final text = [
      if (artist.isNotEmpty) artist,
      if (title.isNotEmpty) title,
    ].join(' - ');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Скопировано',
          style: GoogleFonts.figtree(fontWeight: FontWeight.w600),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppTheme.inkLift,
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Widget _toolbarButton({
    required String label,
    required VoidCallback? onPressed,
    required bool primary,
    bool loading = false,
  }) {
    final enabled = onPressed != null && !loading;
    final bg = primary
        ? (enabled ? _kYellow : _kYellow.withValues(alpha: 0.35))
        : _kChip;
    final fg = primary
        ? Colors.black.withValues(alpha: enabled ? 1 : 0.45)
        : (enabled ? _kIcon : _kMuted);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: primary ? 16 : 14,
            vertical: 10,
          ),
          child: loading
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: primary ? Colors.black : _kYellow,
                  ),
                )
              : Text(
                  label,
                  style: GoogleFonts.figtree(
                    color: fg,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _panelHeader({required bool busy}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Метаданные',
              style: GoogleFonts.syne(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 20,
                letterSpacing: -0.3,
              ),
            ),
          ),
          _toolbarButton(
            label: 'Копировать',
            onPressed: busy ? null : _copyName,
            primary: false,
          ),
          const SizedBox(width: 8),
          _toolbarButton(
            label: 'Сохранить',
            onPressed: busy ? null : _save,
            primary: true,
            loading: _saving,
          ),
        ],
      ),
    );
  }

  Widget _formBody({required bool busy, required double bottomPad}) {
    final path = _track.primaryPath ?? '—';
    final embedded = widget.embedded;
    final hPad = embedded ? 16.0 : (isPhone(context) ? 16.0 : 24.0);
    return Form(
      key: _formKey,
      child: ListView(
        padding: EdgeInsets.fromLTRB(hPad, embedded ? 8 : 12, hPad, bottomPad),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _kContentMaxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CoverSection(
                    existingPath: _track.coverPath,
                    newBytes: _newCoverBytes,
                    removed: _removeCover,
                    compact: embedded,
                    onPick: _pickCover,
                    onPaste: _pasteCover,
                    onClear: _clearCover,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.figtree(
                      color: _kMuted.withValues(alpha: 0.85),
                      fontSize: 11.5,
                      letterSpacing: 0.15,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _ChipAction(
                      onPressed: busy || _track.primaryPath == null
                          ? null
                          : _replaceFile,
                      accent: false,
                      icon: Icons.swap_horiz_rounded,
                      label: _replacing ? 'Замена…' : 'Заменить файл',
                    ),
                  ),
                  const SizedBox(height: 22),
                  _VerifiedToggle(
                    value: _verified,
                    enabled: !busy,
                    onChanged: (v) => setState(() => _verified = v),
                  ),
                  const SizedBox(height: 16),
                  _sectionLabel('Основные'),
                  const SizedBox(height: 10),
                  _field(_title, 'Название', requiredField: true),
                  _field(_note, 'Заметка'),
                  _field(
                    _artist,
                    'Артист (запятая или feat.)',
                    requiredField: true,
                  ),
                  _field(_album, 'Альбом'),
                  _field(_albumArtist, 'Артист альбома'),
                  _field(_producer, 'Продюсер'),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 480;
                      final genre = _field(_genre, 'Жанр');
                      final year = _field(
                        _year,
                        'Год',
                        keyboard: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return null;
                          final n = int.tryParse(v);
                          if (n == null || n < 1000 || n > 2100) {
                            return 'Некорректный год';
                          }
                          return null;
                        },
                      );
                      if (!wide) {
                        return Column(children: [genre, year]);
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 3, child: genre),
                          const SizedBox(width: 10),
                          Expanded(flex: 1, child: year),
                        ],
                      );
                    },
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 480;
                      final trackNo = _field(
                        _trackNumber,
                        'Номер трека',
                        keyboard: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      );
                      final trackTotal = _field(
                        _trackTotal,
                        'Всего треков',
                        keyboard: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      );
                      final disc = _field(
                        _discNumber,
                        'Диск',
                        keyboard: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      );
                      if (!wide) {
                        return Column(
                          children: [trackNo, trackTotal, disc],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: trackNo),
                          const SizedBox(width: 10),
                          Expanded(child: trackTotal),
                          const SizedBox(width: 10),
                          Expanded(child: disc),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  _sectionLabel('Текст'),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _lyrics,
                    maxLines: embedded ? 12 : 16,
                    minLines: embedded ? 8 : 10,
                    style: GoogleFonts.figtree(
                      color: _kIcon,
                      height: 1.45,
                      fontSize: 15,
                    ),
                    cursorColor: _kYellow,
                    decoration: _decoration(
                      'Текст песни',
                      floatingLabel: false,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.redAccent.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Text(
                        _error!,
                        style: GoogleFonts.figtree(
                          color: Colors.redAccent.shade100,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _saving || _replacing;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    if (widget.embedded) {
      return Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _panelHeader(busy: busy),
            Expanded(
              child: _formBody(
                busy: busy,
                bottomPad: 28 + keyboard,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        foregroundColor: _kIcon,
        elevation: 0,
        title: Text(
          'Метаданные',
          style: GoogleFonts.syne(
            color: Colors.white,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _toolbarButton(
              label: 'Копировать',
              onPressed: busy ? null : _copyName,
              primary: false,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _toolbarButton(
              label: 'Сохранить',
              onPressed: busy ? null : _save,
              primary: true,
              loading: _saving,
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          const Positioned.fill(
            child: AmbientBackdrop(
              accent: AppTheme.moss,
              secondary: Color(0xFF2A4A3C),
            ),
          ),
          _formBody(busy: busy, bottomPad: 48 + keyboard),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: GoogleFonts.syne(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 16,
        letterSpacing: -0.2,
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool requiredField = false,
    TextInputType? keyboard,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboard,
        inputFormatters: inputFormatters,
        style: GoogleFonts.figtree(
          color: _kIcon,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
        cursorColor: _kYellow,
        decoration: _decoration(label),
        validator:
            validator ??
            (requiredField
                ? (v) => (v == null || v.trim().isEmpty)
                      ? 'Обязательное поле'
                      : null
                : null),
      ),
    );
  }

  InputDecoration _decoration(String label, {bool floatingLabel = true}) {
    final radius = BorderRadius.circular(14);
    final idle = BorderSide(color: Colors.white.withValues(alpha: 0.04));
    final focused = const BorderSide(color: _kYellow, width: 1.3);

    return InputDecoration(
      labelText: floatingLabel ? label : null,
      hintText: floatingLabel ? null : label,
      labelStyle: GoogleFonts.figtree(
        color: _kMuted,
        fontWeight: FontWeight.w500,
        fontSize: 14,
      ),
      floatingLabelStyle: GoogleFonts.figtree(
        color: _kYellow,
        fontWeight: FontWeight.w700,
        fontSize: 13,
      ),
      hintStyle: GoogleFonts.figtree(
        color: _kMuted.withValues(alpha: 0.75),
        fontWeight: FontWeight.w400,
      ),
      filled: true,
      fillColor: _kCard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: OutlineInputBorder(borderRadius: radius, borderSide: idle),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: idle),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: focused,
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: Colors.redAccent.withValues(alpha: 0.7)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.3),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.03)),
      ),
    );
  }
}

class _CoverSection extends StatelessWidget {
  const _CoverSection({
    required this.existingPath,
    required this.newBytes,
    required this.removed,
    required this.onPick,
    required this.onPaste,
    required this.onClear,
    this.compact = false,
  });

  final String? existingPath;
  final Uint8List? newBytes;
  final bool removed;
  final VoidCallback onPick;
  final VoidCallback onPaste;
  final VoidCallback onClear;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final side = compact ? 112.0 : 148.0;
    Widget image = ColoredBox(
      color: _kChip,
      child: Icon(
        Icons.album_rounded,
        size: compact ? 36 : 48,
        color: _kMuted,
      ),
    );

    if (!removed) {
      if (newBytes != null) {
        image = Image.memory(newBytes!, fit: BoxFit.cover);
      } else if (existingPath != null && File(existingPath!).existsSync()) {
        image = Image.file(File(existingPath!), fit: BoxFit.cover);
      }
    }

    final hasCover =
        !removed &&
        (newBytes != null ||
            (existingPath != null && File(existingPath!).existsSync()));

    final actions = [
      _ChipAction(
        onPressed: onPick,
        accent: true,
        icon: Icons.image_outlined,
        label: 'Загрузить',
      ),
      _ChipAction(
        onPressed: onPaste,
        accent: false,
        icon: Icons.content_paste_rounded,
        label: 'Буфер',
      ),
      _ChipAction(
        onPressed: hasCover || removed ? onClear : null,
        accent: false,
        icon: Icons.delete_outline_rounded,
        label: 'Удалить',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Обложка',
          style: GoogleFonts.syne(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 16,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: side,
              height: side,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: image,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    actions[i],
                  ],
                  if (removed) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Удалится при сохранении',
                      style: GoogleFonts.figtree(
                        color: _kMuted,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChipAction extends StatelessWidget {
  const _ChipAction({
    required this.onPressed,
    required this.accent,
    required this.icon,
    required this.label,
  });

  final VoidCallback? onPressed;
  final bool accent;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final bg = accent
        ? (enabled ? _kYellow : _kYellow.withValues(alpha: 0.35))
        : _kChip;
    final fg = accent
        ? Colors.black.withValues(alpha: enabled ? 1 : 0.4)
        : (enabled ? _kIcon : _kMuted.withValues(alpha: 0.55));

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.figtree(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VerifiedToggle extends StatelessWidget {
  const _VerifiedToggle({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.inkLift.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: enabled ? () => onChanged(!value) : null,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Проверенный трек',
                      style: GoogleFonts.figtree(
                        color: AppTheme.paper,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Метка в библиотеке и плейлисте «Проверенные». В теги и путь файла не пишется.',
                      style: GoogleFonts.figtree(
                        color: AppTheme.paperMuted,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              Checkbox(
                value: value,
                onChanged: enabled ? (v) => onChanged(v ?? false) : null,
                activeColor: _kYellow,
                checkColor: AppTheme.ink,
                side: BorderSide(color: AppTheme.paper.withValues(alpha: 0.35)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
