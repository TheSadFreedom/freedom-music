import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../data/track_key.dart';
import '../models/artist_release.dart';
import '../models/catalog_search.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import '../navigation/library_navigation.dart';
import '../services/library_service.dart';
import '../services/player_service.dart';
import '../theme/app_theme.dart';
import '../utils/breakpoints.dart';
import '../widgets/cover_image.dart';
import '../widgets/home_hero.dart';
import '../widgets/playing_track.dart';
import '../widgets/playlist_mosaic.dart';
import '../widgets/system_playlist_icon.dart';
import '../widgets/track_meta_links.dart';
import '../widgets/track_title_line.dart';
import '../widgets/track_overflow_menu.dart';
import 'playlists_screen.dart';
import 'release_detail_screen.dart';
import 'release_metadata_editor_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  String _appliedQuery = '';
  Timer? _searchTimer;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Clears the home search field and results (e.g. re-tap Home tab).
  void clearSearch() {
    _searchTimer?.cancel();
    _searchController.clear();
    _searchFocus.unfocus();
    if (!mounted) return;
    setState(() {
      _query = '';
      _appliedQuery = '';
    });
  }

  void _scheduleSearch(String value) {
    _searchTimer?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_appliedQuery.isEmpty) return;
      setState(() => _appliedQuery = '');
      return;
    }
    _searchTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() => _appliedQuery = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final playing = context.select<PlayerService, bool>((p) => p.playing);
    final searching = _appliedQuery.trim().isNotEmpty;
    final results = searching
        ? library.searchCatalog(_appliedQuery)
        : CatalogSearch.empty;

    return HomeStage(
      playing: playing,
      child: Padding(
        padding: pagePadding(context),
        child: Column(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: _TopSearch(
                controller: _searchController,
                focusNode: _searchFocus,
                query: _query,
                onChanged: (v) {
                  setState(() => _query = v);
                  _scheduleSearch(v);
                },
                onClear: () {
                  _searchTimer?.cancel();
                  _searchController.clear();
                  setState(() {
                    _query = '';
                    _appliedQuery = '';
                  });
                },
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: searching
                    ? KeyedSubtree(
                        key: const ValueKey('search'),
                        child: _SearchPanel(results: results),
                      )
                    : const KeyedSubtree(
                        key: ValueKey('hero'),
                        child: _LiveHero(),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopSearch extends StatelessWidget {
  const _TopSearch({
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            textAlign: TextAlign.start,
            style: GoogleFonts.figtree(
              color: AppTheme.paper,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
            cursorColor: AppTheme.lime,
            decoration: InputDecoration(
              hintText: 'Треки, артисты, альбомы, плейлисты…',
              hintStyle: GoogleFonts.figtree(
                color: AppTheme.paperMuted.withValues(alpha: 0.85),
                fontSize: 15,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                color: AppTheme.paperMuted.withValues(alpha: 0.9),
                size: 22,
              ),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      onPressed: onClear,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppTheme.paperMuted,
                        size: 20,
                      ),
                    ),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.045),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 14,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Watches playback on its own so search results are not rebuilt every tick.
class _LiveHero extends StatelessWidget {
  const _LiveHero();

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final playing = context.select<PlayerService, bool>(
      (p) => p.playing && p.current != null,
    );
    final current = context.select<PlayerService, Track?>((p) => p.current);
    return _CenteredHero(
      trackCount: library.catalogTracks.length,
      empty: library.isEmpty,
      playing: playing,
      current: current,
      onPlay: library.catalogTracks.isEmpty && current == null
          ? null
          : () {
              final player = context.read<PlayerService>();
              if (player.current != null) {
                player.togglePlayPause();
              } else {
                player.playRandomAll();
              }
            },
    );
  }
}

class _CenteredHero extends StatelessWidget {
  const _CenteredHero({
    required this.trackCount,
    required this.empty,
    required this.playing,
    required this.current,
    required this.onPlay,
  });

  final int trackCount;
  final bool empty;
  final bool playing;
  final Track? current;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    final phone = isPhone(context);
    final vinylSize = phone
        ? (h * 0.30).clamp(180.0, 240.0)
        : (h * 0.38).clamp(240.0, 340.0);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'FREEDOM',
              textAlign: TextAlign.center,
              style: GoogleFonts.syne(
                fontSize: phone ? 40 : 64,
                fontWeight: FontWeight.w800,
                height: 0.92,
                letterSpacing: phone ? 4 : 8,
                color: AppTheme.paper,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: phone ? 28 : 40,
                  height: 2,
                  color: AppTheme.lime,
                ),
                SizedBox(width: phone ? 10 : 14),
                Text(
                  'MUSIC',
                  style: GoogleFonts.syne(
                    fontSize: phone ? 18 : 24,
                    fontWeight: FontWeight.w700,
                    height: 1,
                    letterSpacing: phone ? 6 : 10,
                    color: AppTheme.lime,
                  ),
                ),
                SizedBox(width: phone ? 10 : 14),
                Container(
                  width: phone ? 28 : 40,
                  height: 2,
                  color: AppTheme.lime,
                ),
              ],
            ),
            SizedBox(height: phone ? 16 : 20),
            if (empty)
              Text(
                'Положите треки в music и отсканируйте библиотеку.',
                textAlign: TextAlign.center,
                style: GoogleFonts.figtree(
                  color: AppTheme.paperMuted,
                  fontSize: phone ? 14 : 15,
                  height: 1.45,
                ),
              )
            else
              Text.rich(
                TextSpan(
                  style: GoogleFonts.figtree(
                    color: AppTheme.paperMuted,
                    fontSize: phone ? 14 : 15,
                    height: 1.45,
                    letterSpacing: 0.2,
                  ),
                  children: [
                    const TextSpan(text: 'Случайный поток · '),
                    TextSpan(
                      text: '$trackCount',
                      style: const TextStyle(
                        color: AppTheme.lime,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const TextSpan(text: ' треков'),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
            SizedBox(height: phone ? 28 : 36),
            VinylPlayControl(
              size: vinylSize,
              playing: playing,
              enabled: onPlay != null,
              onPressed: onPlay,
            ),
            SizedBox(height: phone ? 28 : 36),
            SizedBox(
              height: 76,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 420),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.10),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: current == null
                    ? Text(
                        key: const ValueKey('idle'),
                        empty
                            ? 'Сначала отсканируйте библиотеку'
                            : 'Нажмите на пластинку',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.figtree(
                          color: AppTheme.paperMuted.withValues(alpha: 0.75),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.3,
                        ),
                      )
                    : _NowPlaying(
                        key: ValueKey(current!.trackKey),
                        track: current!,
                        onStop: () =>
                            context.read<PlayerService>().stopAndClear(),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({super.key, required this.track, required this.onStop});

  final Track track;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    Widget cover = Container(
      width: 48,
      height: 48,
      color: AppTheme.inkLift,
      child: const Icon(Icons.album_rounded, color: AppTheme.mossBright, size: 22),
    );
    if (track.coverPath != null && File(track.coverPath!).existsSync()) {
      cover = fileCover(context, track.coverPath!, logicalSize: 48);
    }

    return TrackContextMenu(
      actions: standardTrackActions(context, track),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: HomeNowPlayingBar(
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: cover,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'сейчас',
                      style: GoogleFonts.figtree(
                        color: AppTheme.lime,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                      ),
                    ),
                    TrackMetaLinks(
                      track: track,
                      titleStyle: GoogleFonts.syne(
                        color: AppTheme.paper,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                      artistStyle: GoogleFonts.figtree(
                        color: AppTheme.paperMuted,
                        fontSize: 12.5,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: AppTheme.lime,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  mouseCursor: SystemMouseCursors.click,
                  onTap: onStop,
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.stop_rounded,
                      color: AppTheme.ink,
                      size: 22,
                    ),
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

class _SearchSection {
  const _SearchSection({
    required this.title,
    required this.count,
    required this.itemBuilder,
  });

  final String title;
  final int count;
  final Widget Function(BuildContext context, int index) itemBuilder;
}

class _HitStyle {
  const _HitStyle({
    required this.rowHeight,
    required this.mark,
    required this.title,
    required this.detail,
    required this.gap,
  });

  /// Home search columns — two-line hits, readable covers.
  static const compact = _HitStyle(
    rowHeight: 52,
    mark: 40,
    title: 14,
    detail: 12,
    gap: 12,
  );

  static const roomy = _HitStyle(
    rowHeight: 64,
    mark: 48,
    title: 16,
    detail: 13,
    gap: 14,
  );

  final double rowHeight;
  final double mark;
  final double title;
  final double detail;
  final double gap;

  static _HitStyle of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_HitStyleScope>();
    return scope?.style ?? compact;
  }
}

class _HitStyleScope extends InheritedWidget {
  const _HitStyleScope({required this.style, required super.child});

  final _HitStyle style;

  @override
  bool updateShouldNotify(_HitStyleScope oldWidget) => style != oldWidget.style;
}

class _SearchPanel extends StatelessWidget {
  const _SearchPanel({required this.results});

  final CatalogSearch results;

  static const _rowHeight = 52.0;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return Center(
        child: Text(
          'Ничего не найдено',
          style: GoogleFonts.figtree(
            color: AppTheme.paperMuted,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final library = context.read<LibraryService>();
    final sections = <_SearchSection>[
      if (results.tracks.isNotEmpty)
        _SearchSection(
          title: 'Треки',
          count: results.tracks.length,
          itemBuilder: (context, index) {
            final track = results.tracks[index];
            final mark = _HitStyle.of(context).mark;
            final playing = PlayingTrack.watch(context, track.trackKey);
            return TrackContextMenu(
              actions: standardTrackActions(context, track),
              child: _CompactHit(
                title: track.displayTitle,
                note: track.displayNote,
                verified: track.verified,
                detail: track.displayArtist,
                leading: _CoverMark(path: track.coverPath, size: mark),
                titleColor: PlayingTrack.titleColor(playing),
                highlighted: playing,
                onTap: () => context.read<PlayerService>().playTracks(
                  results.tracks,
                  startIndex: index,
                ),
              ),
            );
          },
        ),
      if (results.artists.isNotEmpty)
        _SearchSection(
          title: 'Артисты',
          count: results.artists.length,
          itemBuilder: (context, index) {
            final person = results.artists[index];
            final mark = _HitStyle.of(context).mark;
            return _CompactHit(
              title: person.name,
              detail: _countLabel(person.trackCount),
              leading: _PersonMark(
                photoPath: library.artistPhotoPath(person.name),
                icon: Icons.person_rounded,
                size: mark,
              ),
              onTap: () => openArtistPage(context, person.name),
            );
          },
        ),
      if (results.producers.isNotEmpty)
        _SearchSection(
          title: 'Продюсеры',
          count: results.producers.length,
          itemBuilder: (context, index) {
            final person = results.producers[index];
            final mark = _HitStyle.of(context).mark;
            return _CompactHit(
              title: person.name,
              detail: _countLabel(person.trackCount),
              leading: _PersonMark(
                photoPath: library.artistPhotoPath(person.name),
                icon: Icons.headphones_rounded,
                size: mark,
              ),
              onTap: () => openArtistPage(context, person.name, producer: true),
            );
          },
        ),
      if (results.albums.isNotEmpty)
        _SearchSection(
          title: 'Релизы',
          count: results.albums.length,
          itemBuilder: (context, index) {
            final album = results.albums[index];
            final year = album.release.year;
            final kind = releaseKindLabel(album.release.kind);
            final mark = _HitStyle.of(context).mark;
            return TrackContextMenu(
              actions: releaseMenuActions(context, album.release),
              child: _CompactHit(
                title: metaFieldText(album.release.title),
                detail: year == null
                    ? '$kind · ${album.artist}'
                    : '$kind · ${album.artist} · $year',
                leading: _CoverMark(
                  path: library.releaseCover(album.release),
                  size: mark,
                ),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ReleaseDetailScreen(
                        release: album.release,
                        primaryArtist: album.artist,
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
      if (results.playlists.isNotEmpty)
        _SearchSection(
          title: 'Плейлисты',
          count: results.playlists.length,
          itemBuilder: (context, index) {
            final playlist = results.playlists[index];
            final mark = _HitStyle.of(context).mark;
            return _CompactHit(
              title: playlist.name,
              detail: _countLabel(playlist.trackCount),
              leading: _PlaylistMark(playlist: playlist, size: mark),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        PlaylistDetailScreen(playlistId: playlist.id),
                  ),
                );
              },
            );
          },
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final clustered = sections.length >= 3 && constraints.maxWidth >= 1100;

        Widget columns;
        if (wide) {
          columns = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < sections.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(
                  // Tracks (usually first) get more room when many sections.
                  flex: sections[i].title == 'Треки' && sections.length > 2
                      ? 3
                      : 2,
                  child: _SearchColumn(section: sections[i]),
                ),
              ],
            ],
          );
        } else {
          columns = ListView.separated(
            padding: EdgeInsets.zero,
            itemCount: sections.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) => SizedBox(
              height: (constraints.maxHeight / sections.length)
                  .clamp(180.0, constraints.maxHeight),
              child: _SearchColumn(section: sections[i]),
            ),
          );
        }

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: clustered ? 1180 : double.infinity,
              maxHeight: constraints.maxHeight,
            ),
            child: columns,
          ),
        );
      },
    );
  }
}

class _SearchColumn extends StatelessWidget {
  const _SearchColumn({required this.section});

  final _SearchSection section;

  static const _headerHeight = 36.0;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.inkLift.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.paper.withValues(alpha: 0.07)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slots =
                ((constraints.maxHeight - _headerHeight) /
                        _SearchPanel._rowHeight)
                    .floor();
            final room = slots < 0 ? 0 : slots;
            final overflow = section.count > room && room > 0;
            final shown = overflow
                ? room - 1
                : section.count.clamp(0, room);
            final hidden = section.count - shown;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _headerHeight,
                  child: Row(
                    children: [
                      Text(
                        section.title,
                        style: GoogleFonts.syne(
                          color: AppTheme.paper,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.lime.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${section.count}',
                          style: GoogleFonts.figtree(
                            color: AppTheme.lime,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          height: 1,
                          color: AppTheme.paper.withValues(alpha: 0.08),
                        ),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < shown; i++)
                  section.itemBuilder(context, i),
                if (overflow)
                  _CompactHit(
                    title: 'Ещё $hidden',
                    titleColor: AppTheme.lime,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              _SearchMoreScreen(section: section),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SearchMoreScreen extends StatelessWidget {
  const _SearchMoreScreen({required this.section});

  final _SearchSection section;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.ink,
      body: _HitStyleScope(
        style: _HitStyle.roomy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 24, 4),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    mouseCursor: SystemMouseCursors.click,
                    icon: const Icon(Icons.arrow_back, color: AppTheme.paper),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    section.title,
                    style: GoogleFonts.syne(
                      color: AppTheme.paper,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(24, 4, 28, 24),
                itemExtent: _HitStyle.roomy.rowHeight,
                itemCount: section.count,
                itemBuilder: section.itemBuilder,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _countLabel(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count трек';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$count трека';
  }
  return '$count треков';
}

class _CompactHit extends StatelessWidget {
  const _CompactHit({
    required this.title,
    required this.onTap,
    this.note,
    this.detail,
    this.leading,
    this.titleColor = AppTheme.paper,
    this.highlighted = false,
    this.verified = false,
  });

  final String title;
  final String? note;
  final String? detail;
  final Widget? leading;
  final Color titleColor;
  final bool highlighted;
  final bool verified;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = _HitStyle.of(context);
    final hasDetail = detail != null && detail!.isNotEmpty;
    return SizedBox(
      height: style.rowHeight,
      child: Material(
        color: PlayingTrack.surface(highlighted),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.white.withValues(alpha: 0.04),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  SizedBox(width: style.gap),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TrackTitleLine(
                        title: title,
                        note: note,
                        verified: verified,
                        style: GoogleFonts.figtree(
                          color: titleColor,
                          fontWeight: PlayingTrack.titleWeight(highlighted),
                          fontSize: style.title,
                          height: 1.15,
                        ),
                      ),
                      if (hasDetail) ...[
                        const SizedBox(height: 2),
                        Text(
                          detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.figtree(
                            color: AppTheme.paperMuted,
                            fontSize: style.detail,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonMark extends StatelessWidget {
  const _PersonMark({
    required this.photoPath,
    required this.icon,
    this.size = 22,
  });

  final String? photoPath;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final path = photoPath;
    Widget child = Icon(icon, color: AppTheme.ink, size: size * 0.55);
    if (path != null && File(path).existsSync()) {
      child = fileCover(context, path, logicalSize: size);
    }
    return ClipOval(
      child: ColoredBox(
        color: AppTheme.lime,
        child: SizedBox(width: size, height: size, child: child),
      ),
    );
  }
}

class _CoverMark extends StatelessWidget {
  const _CoverMark({required this.path, this.size = 22});

  final String? path;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget child = Icon(
      Icons.album,
      color: AppTheme.mossBright,
      size: size * 0.7,
    );
    final cover = path;
    if (cover != null && File(cover).existsSync()) {
      child = fileCover(context, cover, logicalSize: size);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: AppTheme.inkLift,
        child: SizedBox(width: size, height: size, child: child),
      ),
    );
  }
}

class _PlaylistMark extends StatelessWidget {
  const _PlaylistMark({required this.playlist, this.size = 22});

  final Playlist playlist;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (Color background, Color foreground) = switch (playlist.systemKind) {
      Playlist.kindNew => (AppTheme.lime, AppTheme.ink),
      Playlist.kindVerified => (AppTheme.lime, const Color(0xFF141414)),
      Playlist.kindUnverified => (const Color(0xFF2A2A2A), AppTheme.paperMuted),
      Playlist.kindIncomplete => (AppTheme.lime, const Color(0xFF141414)),
      Playlist.kindNoProducer => (AppTheme.mossBright, const Color(0xFF141414)),
      Playlist.kindMissingGenre => (
        AppTheme.lime,
        const Color(0xFF141414),
      ),
      Playlist.kindMissingLyrics => (
        AppTheme.mossBright,
        const Color(0xFF141414),
      ),
      Playlist.kindMetadataReady => (AppTheme.lime, const Color(0xFF141414)),
      Playlist.kindTrash => (const Color(0xFF3A3A3A), AppTheme.ember),
      _ => (AppTheme.inkLift, AppTheme.mossBright),
    };
    final cover = playlist.coverPath;
    Widget child = SystemPlaylistIcon(
      kind: playlist.systemKind,
      color: foreground,
      size: size * 0.62,
    );
    if (cover != null && cover.isNotEmpty && File(cover).existsSync()) {
      child = fileCover(context, cover, logicalSize: size);
    } else if (!playlist.isSystem) {
      child = PlaylistMosaicLoader(playlistId: playlist.id, fallback: child);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: background,
        child: SizedBox(width: size, height: size, child: child),
      ),
    );
  }
}
