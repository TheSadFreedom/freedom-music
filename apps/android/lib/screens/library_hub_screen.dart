import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../services/library_service.dart';
import '../theme/app_theme.dart';
import '../widgets/pill_segmented.dart';
import 'new_releases_screen.dart';
import 'playlists_screen.dart';

enum _HubMode { playlists, newReleases }

/// Single bottom-nav tab: playlists and new releases behind a mode switcher.
class LibraryHubScreen extends StatefulWidget {
  const LibraryHubScreen({super.key});

  @override
  State<LibraryHubScreen> createState() => _LibraryHubScreenState();
}

class _LibraryHubScreenState extends State<LibraryHubScreen> {
  _HubMode _mode = _HubMode.playlists;

  @override
  Widget build(BuildContext context) {
    final playlists = _mode == _HubMode.playlists;
    final library = context.watch<LibraryService>();
    final systemCount = library.playlists
        .where((p) => p.isSystem && !p.isMetaCatalog)
        .length;
    final mineCount = library.playlists.where((p) => !p.isSystem).length;
    final genreCount = library.tracksByGenre().length;
    final playlistTotal = systemCount + mineCount + genreCount + 1;

    final subtitle = playlists
        ? '$playlistTotal · свои, жанры, календарь'
        : 'Отслеживаемые артисты';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: Text.rich(
                        key: ValueKey('$_mode-$subtitle'),
                        TextSpan(
                          children: [
                            TextSpan(
                              text: playlists ? 'Подборки' : 'Новинки',
                              style: GoogleFonts.syne(
                                color: AppTheme.paper,
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                                letterSpacing: -0.4,
                              ),
                            ),
                            TextSpan(
                              text: '  $subtitle',
                              style: GoogleFonts.figtree(
                                color: AppTheme.paperMuted,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                height: 1.1,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              PillSegmented<_HubMode>(
                expand: true,
                selected: _mode,
                onChanged: (mode) {
                  if (mode == _mode) return;
                  setState(() => _mode = mode);
                },
                segments: const [
                  PillSegment(
                    value: _HubMode.playlists,
                    label: 'Плейлисты',
                  ),
                  PillSegment(
                    value: _HubMode.newReleases,
                    label: 'Новинки',
                  ),
                ],
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _mode.index,
            sizing: StackFit.expand,
            children: [
              TickerMode(
                enabled: playlists,
                child: const PlaylistsScreen(embedded: true),
              ),
              TickerMode(
                enabled: !playlists,
                child: const NewReleasesScreen(embedded: true),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
