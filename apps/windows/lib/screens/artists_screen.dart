import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../new_releases/watchlist_store.dart';
import '../services/library_service.dart';
import '../theme/app_theme.dart';
import '../widgets/cover_image.dart';
import '../widgets/pill_segmented.dart';
import '../widgets/screen_title.dart';
import '../widgets/verified_badge.dart';
import 'artist_detail_screen.dart';

enum _PeopleMode { artists, producers }

enum _ArtistSort { plays, tracks, name }

class _SortOption {
  const _SortOption({
    required this.value,
    required this.label,
    required this.icon,
  });

  final _ArtistSort value;
  final String label;
  final IconData icon;
}

const _sortOptions = <_SortOption>[
  _SortOption(
    value: _ArtistSort.plays,
    label: 'Прослушивания',
    icon: Icons.headphones_rounded,
  ),
  _SortOption(
    value: _ArtistSort.tracks,
    label: 'Треки',
    icon: Icons.music_note_rounded,
  ),
  _SortOption(
    value: _ArtistSort.name,
    label: 'А–Я',
    icon: Icons.sort_by_alpha_rounded,
  ),
];

class _ArtistRow {
  const _ArtistRow({
    required this.name,
    required this.tracks,
    required this.playCount,
    required this.rank,
    required this.trackCount,
    required this.allVerified,
    required this.coverPath,
  });

  final String name;
  final List<Track> tracks;
  final int playCount;
  final int rank;
  final int trackCount;
  final bool allVerified;
  final String? coverPath;
}

class ArtistsScreen extends StatefulWidget {
  const ArtistsScreen({super.key});

  @override
  State<ArtistsScreen> createState() => _ArtistsScreenState();
}

class _ArtistsScreenState extends State<ArtistsScreen> {
  Map<String, int> _playCounts = {};
  bool _loadingCounts = true;
  bool _refreshing = false;
  final _number = NumberFormat('#,###', 'ru');
  final _searchController = TextEditingController();
  String _query = '';
  _PeopleMode _mode = _PeopleMode.artists;
  _ArtistSort _sort = _ArtistSort.plays;
  Set<String> _trackedNames = {};

  List<_ArtistRow> _rows = const [];
  int? _rowsCacheKey;

  bool get _isProducers => _mode == _PeopleMode.producers;

  @override
  void initState() {
    super.initState();
    WatchlistStore.revision.addListener(_loadTrackedNames);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPlayCounts();
      _loadTrackedNames();
    });
  }

  Future<void> _loadTrackedNames() async {
    try {
      final paths = context.read<LibraryService>().paths;
      final list = await WatchlistStore.inDataDir(paths.dataDir).load();
      if (!mounted) return;
      setState(() {
        _trackedNames = {
          for (final a in list)
            if (a.tracked) WatchlistStore.normalizeName(a.name),
        };
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _trackedNames = {});
    }
  }

  @override
  void dispose() {
    WatchlistStore.revision.removeListener(_loadTrackedNames);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPlayCounts() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final library = context.read<LibraryService>();
    final counts = await library.playCountsAllTime();
    if (!mounted) return;
    setState(() {
      _playCounts = counts;
      _loadingCounts = false;
      _refreshing = false;
      _rowsCacheKey = null;
    });
  }

  static String? _coverFromTracks(List<Track> tracks) {
    for (final t in tracks) {
      final path = t.coverPath;
      if (path != null && path.isNotEmpty) return path;
    }
    return null;
  }

  List<_ArtistRow> _ensureRows(LibraryService library) {
    final source = _isProducers
        ? library.tracksByProducer()
        : library.tracksByArtistForTab();
    final key = Object.hash(
      _mode,
      identityHashCode(source),
      identityHashCode(_playCounts),
      library.playStatsEpoch,
      _query,
      _sort,
      _loadingCounts,
    );
    if (_rowsCacheKey == key) return _rows;

    final q = _query.trim();
    final filtered = <MapEntry<String, List<Track>>>[];
    for (final e in source.entries) {
      if (_isProducers) {
        if (q.isNotEmpty && !library.producerCardMatchesQuery(e.key, q)) {
          continue;
        }
      } else if (q.isNotEmpty) {
        if (!library.artistCardMatchesQuery(e.key, q)) continue;
      } else if (!library.artistCardHasOwnReleases(e.key)) {
        continue;
      }
      filtered.add(e);
    }

    final rows = <_ArtistRow>[
      for (final e in filtered)
        _ArtistRow(
          name: e.key,
          tracks: e.value,
          playCount: e.value.fold<int>(
            0,
            (sum, t) => sum + (_playCounts[t.trackKey] ?? 0),
          ),
          rank: 0,
          trackCount: e.value.length,
          allVerified: e.value.isNotEmpty && e.value.every((t) => t.verified),
          coverPath: _coverFromTracks(e.value),
        ),
    ];

    int byName(_ArtistRow a, _ArtistRow b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());

    rows.sort((a, b) {
      final byPlay = b.playCount.compareTo(a.playCount);
      if (byPlay != 0) return byPlay;
      return byName(a, b);
    });
    final rankByName = <String, int>{
      for (var i = 0; i < rows.length; i++) rows[i].name: i + 1,
    };

    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      rows[i] = _ArtistRow(
        name: r.name,
        tracks: r.tracks,
        playCount: r.playCount,
        rank: rankByName[r.name] ?? 0,
        trackCount: r.trackCount,
        allVerified: r.allVerified,
        coverPath: r.coverPath,
      );
    }

    rows.sort((a, b) {
      switch (_sort) {
        case _ArtistSort.plays:
          final byPlay = b.playCount.compareTo(a.playCount);
          if (byPlay != 0) return byPlay;
          return byName(a, b);
        case _ArtistSort.tracks:
          final byTracks = b.trackCount.compareTo(a.trackCount);
          if (byTracks != 0) return byTracks;
          return byName(a, b);
        case _ArtistSort.name:
          return byName(a, b);
      }
    });

    _rows = rows;
    _rowsCacheKey = key;
    return _rows;
  }

  Future<void> _openArtist(_ArtistRow row) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArtistDetailScreen(
          artist: row.name,
          tracks: row.tracks,
          playCount: row.playCount,
          chartRank: row.rank,
          trackPlayCounts: _playCounts,
          byProducer: _isProducers,
        ),
      ),
    );
    await Future.wait([
      _loadPlayCounts(),
      if (!_isProducers) _loadTrackedNames(),
    ]);
  }

  void _setMode(_PeopleMode mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _rowsCacheKey = null;
    });
  }

  static const _cardWidth = 336.0;
  static const _cardHeight = 432.0;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();

    if (library.isEmpty) {
      return const Center(
        child: Text('Нет треков. Сканируйте папку music в Настройках.'),
      );
    }

    final rows = _loadingCounts ? const <_ArtistRow>[] : _ensureRows(library);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenTitle(
          title: _isProducers ? 'Продюсеры' : 'Артисты',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PillSegmented<_PeopleMode>(
                selected: _mode,
                onChanged: _setMode,
                segments: const [
                  PillSegment(
                    value: _PeopleMode.artists,
                    label: 'Артисты',
                  ),
                  PillSegment(
                    value: _PeopleMode.producers,
                    label: 'Продюсеры',
                  ),
                ],
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _refreshing ? null : _loadPlayCounts,
                visualDensity: VisualDensity.compact,
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, color: AppTheme.paper),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final search = _SearchField(
                controller: _searchController,
                query: _query,
                onChanged: (v) => setState(() {
                  _query = v;
                  _rowsCacheKey = null;
                }),
                onClear: () {
                  _searchController.clear();
                  setState(() {
                    _query = '';
                    _rowsCacheKey = null;
                  });
                },
              );
              final sort = _ArtistSortSwitcher(
                selected: _sort,
                onChanged: (value) => setState(() {
                  _sort = value;
                  _rowsCacheKey = null;
                }),
              );

              if (wide) {
                return Row(
                  children: [
                    Expanded(child: search),
                    const SizedBox(width: 18),
                    sort,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  search,
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerLeft, child: sort),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: _loadingCounts
              ? const Center(child: CircularProgressIndicator())
              : rows.isEmpty
              ? Center(
                  child: Text(
                    _query.trim().isEmpty
                        ? (_isProducers ? 'Нет продюсеров' : 'Нет артистов')
                        : 'Ничего не найдено',
                    style: GoogleFonts.figtree(
                      color: AppTheme.paperMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: _cardWidth,
                    mainAxisExtent: _cardHeight,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 14,
                  ),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    return _ArtistTile(
                      index: index + 1,
                      row: row,
                      photoPath:
                          library.artistPhotoPath(row.name) ?? row.coverPath,
                      highlight:
                          _sort == _ArtistSort.plays &&
                          row.rank > 0 &&
                          row.rank <= 3,
                      tracked: !_isProducers &&
                          _trackedNames.contains(
                            WatchlistStore.normalizeName(row.name),
                          ),
                      tracksLabel:
                          '${_number.format(row.trackCount)} ${_trackWord(row.trackCount)}',
                      playsLabel:
                          '${_number.format(row.playCount)} ${_listenWord(row.playCount)}',
                      onTap: () => _openArtist(row),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _trackWord(int n) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return 'трек';
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
      return 'трека';
    }
    return 'треков';
  }

  String _listenWord(int n) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return 'прослушивание';
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
      return 'прослушивания';
    }
    return 'прослушиваний';
  }
}

class _ArtistSortSwitcher extends StatelessWidget {
  const _ArtistSortSwitcher({required this.selected, required this.onChanged});

  final _ArtistSort selected;
  final ValueChanged<_ArtistSort> onChanged;

  static const _accent = AppTheme.lime;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.inkLift.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.paper.withValues(alpha: 0.08)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in _sortOptions)
              _SortSegmentButton(
                option: option,
                selected: option.value == selected,
                onTap: () {
                  if (option.value != selected) onChanged(option.value);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _SortSegmentButton extends StatelessWidget {
  const _SortSegmentButton({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final _SortOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(999),
        splashColor: Colors.black.withValues(alpha: 0.08),
        highlightColor: Colors.black.withValues(alpha: 0.04),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? _ArtistSortSwitcher._accent : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                option.icon,
                size: 15,
                color: selected ? AppTheme.ink : AppTheme.paperMuted,
              ),
              const SizedBox(width: 7),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                style: GoogleFonts.figtree(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  letterSpacing: -0.1,
                  height: 1.15,
                  color: selected ? AppTheme.ink : AppTheme.paperMuted,
                ),
                child: Text(option.label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      style: GoogleFonts.figtree(
        color: AppTheme.paper,
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      cursorColor: AppTheme.lime,
      decoration: InputDecoration(
        hintText: 'Поиск артиста',
        hintStyle: GoogleFonts.figtree(color: AppTheme.paperMuted),
        prefixIcon: const Icon(
          Icons.search_rounded,
          color: AppTheme.paperMuted,
        ),
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                onPressed: onClear,
                icon: const Icon(
                  Icons.close_rounded,
                  color: AppTheme.paperMuted,
                ),
              ),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: AppTheme.paper.withValues(alpha: 0.06)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: AppTheme.paper.withValues(alpha: 0.06)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: AppTheme.lime.withValues(alpha: 0.45)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      ),
    );
  }
}

class _ArtistTile extends StatefulWidget {
  const _ArtistTile({
    required this.index,
    required this.row,
    required this.photoPath,
    required this.highlight,
    required this.tracked,
    required this.tracksLabel,
    required this.playsLabel,
    required this.onTap,
  });

  final int index;
  final _ArtistRow row;
  final String? photoPath;
  final bool highlight;
  final bool tracked;
  final String tracksLabel;
  final String playsLabel;
  final VoidCallback onTap;

  @override
  State<_ArtistTile> createState() => _ArtistTileState();
}

class _ArtistTileState extends State<_ArtistTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final accent = widget.highlight ? AppTheme.lime : AppTheme.mossBright;
    final indexLabel = widget.index.toString().padLeft(2, '0');

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                transform: Matrix4.translationValues(0, _hovered ? -3 : 0, 0),
                transformAlignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _hovered
                        ? accent.withValues(alpha: 0.4)
                        : Colors.transparent,
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: _hovered ? 0.35 : 0.18,
                      ),
                      blurRadius: _hovered ? 28 : 16,
                      offset: Offset(0, _hovered ? 14 : 8),
                    ),
                    if (_hovered)
                      BoxShadow(
                        color: accent.withValues(alpha: 0.14),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20.5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: AppTheme.inkLift),
                      _ArtistPhoto(path: widget.photoPath),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x330C1210),
                              Color(0x000C1210),
                              Color(0xB30C1210),
                              Color(0xF20C1210),
                            ],
                            stops: [0, 0.35, 0.72, 1],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        left: 12,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: widget.highlight
                                  ? accent.withValues(alpha: 0.55)
                                  : AppTheme.paper.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              indexLabel,
                              style: GoogleFonts.figtree(
                                color: widget.highlight
                                    ? accent
                                    : AppTheme.paper.withValues(alpha: 0.9),
                                fontWeight: FontWeight.w800,
                                fontSize: 11.5,
                                letterSpacing: 0.6,
                                height: 1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.tracked)
                        Positioned(
                          top: 12,
                          right: 12,
                          child: Tooltip(
                            message: 'Отслеживается в Новинках',
                            waitDuration: const Duration(milliseconds: 280),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppTheme.lime.withValues(alpha: 0.55),
                                ),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(
                                  Icons.notifications_active_rounded,
                                  size: 16,
                                  color: AppTheme.lime,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 14,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    row.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.syne(
                                      color: AppTheme.paper,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 18,
                                      height: 1.1,
                                      letterSpacing: -0.45,
                                    ),
                                  ),
                                ),
                                if (row.allVerified) ...[
                                  const SizedBox(width: 6),
                                  const VerifiedBadge(verified: true, size: 15),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${widget.tracksLabel}  ·  ${widget.playsLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.figtree(
                                color: widget.highlight
                                    ? accent.withValues(alpha: 0.92)
                                    : AppTheme.paper.withValues(alpha: 0.72),
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistPhoto extends StatelessWidget {
  const _ArtistPhoto({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    final photo = path;
    if (photo == null) {
      return Center(
        child: Icon(
          Icons.person_rounded,
          size: 52,
          color: AppTheme.paperMuted.withValues(alpha: 0.45),
        ),
      );
    }

    return fileCover(
      context,
      photo,
      logicalSize: 360,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, _, _) => Center(
        child: Icon(
          Icons.person_rounded,
          size: 52,
          color: AppTheme.paperMuted.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}
