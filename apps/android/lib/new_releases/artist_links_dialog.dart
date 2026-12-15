import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';
import 'release_fetch.dart';

class ArtistLinksDraft {
  const ArtistLinksDraft({
    required this.yandexUrl,
    required this.spotifyUrl,
    required this.youtubeMusicUrl,
  });

  final String yandexUrl;
  final String spotifyUrl;
  final String youtubeMusicUrl;

  bool get hasAny =>
      yandexUrl.trim().isNotEmpty ||
      spotifyUrl.trim().isNotEmpty ||
      youtubeMusicUrl.trim().isNotEmpty;
}

Future<ArtistLinksDraft?> showArtistLinksDialog(
  BuildContext context, {
  String? yandexUrl,
  String? spotifyUrl,
  String? youtubeMusicUrl,
  String title = 'Ссылки артиста',
}) {
  return showDialog<ArtistLinksDraft>(
    context: context,
    builder: (context) => _ArtistLinksDialog(
      title: title,
      initialYandex: yandexUrl ?? '',
      initialSpotify: spotifyUrl ?? '',
      initialYoutubeMusic: youtubeMusicUrl ?? '',
    ),
  );
}

class _ArtistLinksDialog extends StatefulWidget {
  const _ArtistLinksDialog({
    required this.title,
    required this.initialYandex,
    required this.initialSpotify,
    required this.initialYoutubeMusic,
  });

  final String title;
  final String initialYandex;
  final String initialSpotify;
  final String initialYoutubeMusic;

  @override
  State<_ArtistLinksDialog> createState() => _ArtistLinksDialogState();
}

class _ArtistLinksDialogState extends State<_ArtistLinksDialog> {
  late final TextEditingController _yandex;
  late final TextEditingController _spotify;
  late final TextEditingController _youtubeMusic;
  String? _error;

  @override
  void initState() {
    super.initState();
    _yandex = TextEditingController(text: widget.initialYandex);
    _spotify = TextEditingController(text: widget.initialSpotify);
    _youtubeMusic = TextEditingController(text: widget.initialYoutubeMusic);
  }

  @override
  void dispose() {
    _yandex.dispose();
    _spotify.dispose();
    _youtubeMusic.dispose();
    super.dispose();
  }

  void _submit() {
    final ym = _yandex.text.trim();
    final sp = _spotify.text.trim();
    final yt = _youtubeMusic.text.trim();
    if (ym.isNotEmpty && detectSource(ym) != DetectedSource.yandex) {
      setState(() => _error = 'Неверная ссылка Яндекс Музыки');
      return;
    }
    if (sp.isNotEmpty && detectSource(sp) != DetectedSource.spotify) {
      setState(() => _error = 'Неверная ссылка Spotify');
      return;
    }
    if (yt.isNotEmpty && detectSource(yt) != DetectedSource.youtubeMusic) {
      setState(() => _error = 'Неверная ссылка YouTube Music');
      return;
    }
    Navigator.of(context).pop(
      ArtistLinksDraft(
        yandexUrl: ym,
        spotifyUrl: sp,
        youtubeMusicUrl: yt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.inkLift,
      title: Text(
        widget.title,
        style: GoogleFonts.syne(
          color: AppTheme.paper,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Field(
              controller: _yandex,
              label: 'Яндекс Музыка',
              hint: 'https://music.yandex.ru/artist/…',
            ),
            const SizedBox(height: 12),
            _Field(
              controller: _spotify,
              label: 'Spotify',
              hint: 'https://open.spotify.com/artist/…',
            ),
            const SizedBox(height: 12),
            _Field(
              controller: _youtubeMusic,
              label: 'YouTube Music',
              hint: 'https://music.youtube.com/@… или /channel/…',
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  style: GoogleFonts.figtree(
                    color: AppTheme.ember,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Отмена',
            style: GoogleFonts.figtree(color: AppTheme.paperMuted),
          ),
        ),
        FilledButton(
          onPressed: _submit,
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.lime,
            foregroundColor: AppTheme.ink,
          ),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
  });

  final TextEditingController controller;
  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      style: GoogleFonts.figtree(color: AppTheme.paper, fontSize: 14),
      cursorColor: AppTheme.lime,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: GoogleFonts.figtree(color: AppTheme.paperMuted),
        hintStyle: GoogleFonts.figtree(
          color: AppTheme.paperMuted.withValues(alpha: 0.7),
        ),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppTheme.paper.withValues(alpha: 0.12)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppTheme.paper.withValues(alpha: 0.12)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTheme.lime, width: 1.4),
        ),
      ),
    );
  }
}
