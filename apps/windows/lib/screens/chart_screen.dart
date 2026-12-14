import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../data/database.dart';
import '../data/track_key.dart';
import '../models/artist_release.dart';
import '../models/track.dart';
import '../navigation/library_navigation.dart';
import '../screens/metadata_editor_screen.dart';
import '../screens/release_detail_screen.dart';
import '../screens/release_metadata_editor_screen.dart';
import '../services/library_service.dart';
import '../services/player_service.dart';
import '../services/settings_service.dart';
import '../theme/app_theme.dart';
import '../utils/duration_format.dart';
import '../widgets/playing_track.dart';
import '../widgets/screen_title.dart';
import '../widgets/track_cover_play.dart';
import '../widgets/track_meta_links.dart';
import '../widgets/track_overflow_menu.dart';

enum _RankDelta { up, down, same, newEntry }

class _ChartRow {
  const _ChartRow({
    required this.rank,
    required this.entry,
    required this.delta,
  });

  final int rank;
  final ChartEntry entry;
  final _RankDelta delta;
}

class _AlbumChartRow {
  const _AlbumChartRow({
    required this.rank,
    required this.release,
    required this.artist,
    required this.listens,
    required this.delta,
  });

  final int rank;
  final ArtistRelease release;
  final String artist;
  final int listens;
  final _RankDelta delta;
}

class _ChartData {
  const _ChartData({
    required this.tracks,
    required this.albums,
    required this.playCounts,
    required this.albumSnapshot,
  });

  final List<_ChartRow> tracks;
  final List<_AlbumChartRow> albums;
  final Map<String, int> playCounts;
  final Map<String, int> albumSnapshot;
}

class ChartScreen extends StatefulWidget {
  const ChartScreen({super.key});

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen> {
  Future<_ChartData>? _future;
  bool _refreshing = false;
  int? _playStatsEpoch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final epoch = context.watch<LibraryService>().playStatsEpoch;
    if (_future == null || _playStatsEpoch != epoch) {
      _playStatsEpoch = epoch;
      _future = _load();
    }
  }

  Future<_ChartData> _load() async {
    final library = context.read<LibraryService>();
    final settings = context.read<SettingsService>();
    final entries = await library.chart(ChartPeriod.allTime);
    final playCounts = await library.playCountsAllTime();
    final trackSnapshot = settings.chartSnapshot(ChartPeriod.allTime.name);
    final albumSnapshot = settings.chartSnapshot('albums');
    final trackRows = _rankTracks(entries, trackSnapshot);
    final albumRows = _rankAlbums(
      library.catalogTracks,
      playCounts,
      albumSnapshot,
    );
    await settings.saveChartSnapshot(ChartPeriod.allTime.name, {
      for (final row in trackRows) row.entry.track.trackKey: row.rank,
    });
    await settings.saveChartSnapshot('albums', {
      for (final row in albumRows) _albumKey(row.release, row.artist): row.rank,
    });
    return _ChartData(
      tracks: trackRows,
      albums: albumRows,
      playCounts: playCounts,
      albumSnapshot: albumSnapshot,
    );
  }

  List<_ChartRow> _rankTracks(List<ChartEntry> entries, Map<String, int> prev) {
    final rows = <_ChartRow>[];
    for (var i = 0; i < entries.length; i++) {
      final rank = i + 1;
      rows.add(
        _ChartRow(
          rank: rank,
          entry: entries[i],
          delta: _delta(prev, entries[i].track.trackKey, rank),
        ),
      );
    }
    return rows;
  }

  List<_AlbumChartRow> _rankAlbums(
    List<Track> tracks,
    Map<String, int> playCounts,
    Map<String, int> prev,
  ) {
    final groups = <String, List<Track>>{};
    final artistLabel = <String, String>{};
    final albumLabel = <String, String>{};
    for (final track in tracks) {
      final album = track.displayAlbum.trim();
      if (album.isEmpty || album.toLowerCase() == 'unknown') continue;
      final artist =
          (track.albumArtist != null && track.albumArtist!.trim().isNotEmpty)
          ? track.albumArtist!.trim()
          : track.displayArtist;
      final key = '${artist.toLowerCase()}\u0001${album.toLowerCase()}';
      groups.putIfAbsent(key, () => []).add(track);
      artistLabel.putIfAbsent(key, () => artist);
      albumLabel.putIfAbsent(key, () => album);
    }

    final ranked = <_AlbumChartRow>[];
    for (final entry in groups.entries) {
      final list = entry.value;
      if (list.length <= 1) continue;
      list.sort((a, b) {
        final ta = a.trackNumber ?? 9999;
        final tb = b.trackNumber ?? 9999;
        if (ta != tb) return ta.compareTo(tb);
        return a.displayTitle.toLowerCase().compareTo(
          b.displayTitle.toLowerCase(),
        );
      });
      final years = list.map((t) => t.year).whereType<int>().toList();
      String? cover;
      for (final track in list) {
        final path = track.coverPath;
        if (path != null && path.isNotEmpty) {
          cover = path;
          break;
        }
      }
      final release = ArtistRelease(
        title: albumLabel[entry.key]!,
        tracks: list,
        kind: ReleaseKind.album,
        year: years.isEmpty ? null : years.reduce((a, b) => a > b ? a : b),
        coverPath: cover,
      );
      ranked.add(
        _AlbumChartRow(
          rank: 0,
          release: release,
          artist: artistLabel[entry.key]!,
          listens: releaseListenCount(release, playCounts),
          delta: _RankDelta.same,
        ),
      );
    }
    ranked.sort((a, b) {
      final byListens = b.listens.compareTo(a.listens);
      if (byListens != 0) return byListens;
      final byTitle = a.release.title.toLowerCase().compareTo(
        b.release.title.toLowerCase(),
      );
      if (byTitle != 0) return byTitle;
      return a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    });
    return [
      for (var i = 0; i < ranked.length; i++)
        _AlbumChartRow(
          rank: i + 1,
          release: ranked[i].release,
          artist: ranked[i].artist,
          listens: ranked[i].listens,
          delta: _delta(
            prev,
            _albumKey(ranked[i].release, ranked[i].artist),
            i + 1,
          ),
        ),
    ];
  }

  _RankDelta _delta(Map<String, int> prev, String key, int rank) {
    final old = prev[key];
    if (old == null) {
      return prev.isEmpty ? _RankDelta.same : _RankDelta.newEntry;
    }
    if (old == rank) return _RankDelta.same;
    return old > rank ? _RankDelta.up : _RankDelta.down;
  }

  String _albumKey(ArtistRelease release, String artist) =>
      '${artist.toLowerCase()}\u0001${release.title.toLowerCase()}';

  void _reload() {
    setState(() {
      _refreshing = true;
      _future = _load().whenComplete(() {
        if (mounted) setState(() => _refreshing = false);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final player = context.read<PlayerService>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenTitle(
          title: 'Чарт',
          trailing: Tooltip(
            message: 'Обновить',
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _refreshing ? null : _reload,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: _refreshing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.lime,
                            ),
                          )
                        : Icon(
                            Icons.refresh_rounded,
                            color: AppTheme.paper.withValues(alpha: 0.85),
                            size: 22,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            'По прослушиваниям · за всё время',
            style: GoogleFonts.figtree(
              color: AppTheme.paperMuted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: library.isEmpty
              ? Center(
                  child: Text(
                    'Нет треков. Сканируйте папку music в Настройках.',
                    style: GoogleFonts.figtree(
                      color: AppTheme.paperMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : FutureBuilder<_ChartData>(
                  key: ValueKey(
                    'chart-${library.catalogTracks.length}-${library.playStatsEpoch}',
                  ),
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: CircularProgressIndicator(color: AppTheme.lime),
                      );
                    }
                    final data = snapshot.data;
                    if (data == null) return const SizedBox.shrink();
                    final rows = [
                      for (final row in data.tracks)
                        _ChartRow(
                          rank: row.rank,
                          delta: row.delta,
                          entry: ChartEntry(
                            track: library.resolveTrack(row.entry.track),
                            playCount: row.entry.playCount,
                          ),
                        ),
                    ];
                    final albums = _rankAlbums(
                      library.catalogTracks,
                      data.playCounts,
                      data.albumSnapshot,
                    );
                    final tracks = rows.map((r) => r.entry.track).toList();

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _ChartColumn(
                            title: 'Треки',
                            count: rows.length,
                            child: rows.isEmpty
                                ? const _ChartEmpty(text: 'Нет треков')
                                : ListView.builder(
                                    padding: const EdgeInsets.only(
                                      bottom: 16,
                                    ),
                                    itemExtent: 64,
                                    itemCount: rows.length,
                                    itemBuilder: (context, index) {
                                      final row = rows[index];
                                      return _ChartTrackRow(
                                        row: row,
                                        onPlay: () => player.playTracks(
                                          tracks,
                                          startIndex: index,
                                        ),
                                        onEdit: () async {
                                          final ok = await openMetadataEditor(
                                            context,
                                            row.entry.track,
                                          );
                                          if (ok && mounted) _reload();
                                        },
                                      );
                                    },
                                  ),
                          ),
                        ),
                        Container(
                          width: 1,
                          margin: const EdgeInsets.symmetric(vertical: 12),
                          color: AppTheme.paper.withValues(alpha: 0.08),
                        ),
                        Expanded(
                          child: _ChartColumn(
                            title: 'Альбомы',
                            count: albums.length,
                            child: _AlbumChartList(
                              rows: albums,
                              onEdited: _reload,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ChartColumn extends StatelessWidget {
  const _ChartColumn({
    required this.title,
    required this.count,
    required this.child,
  });

  final String title;
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 16, 10),
          child: Row(
            children: [
              Text(
                title,
                style: GoogleFonts.syne(
                  color: AppTheme.paper,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.paper.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.figtree(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.paperMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _ChartEmpty extends StatelessWidget {
  const _ChartEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        text,
        style: GoogleFonts.figtree(
          color: AppTheme.paperMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _AlbumChartList extends StatelessWidget {
  const _AlbumChartList({required this.rows, required this.onEdited});

  final List<_AlbumChartRow> rows;
  final VoidCallback onEdited;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return const _ChartEmpty(text: 'Нет альбомов');
    }
    final player = context.read<PlayerService>();
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemExtent: 78,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        return _AlbumChartTile(
          row: row,
          onPlay: () => player.playTracks(row.release.tracks),
          onEdited: onEdited,
        );
      },
    );
  }
}

class _AlbumChartTile extends StatelessWidget {
  const _AlbumChartTile({
    required this.row,
    required this.onPlay,
    required this.onEdited,
  });

  final _AlbumChartRow row;
  final VoidCallback onPlay;
  final VoidCallback onEdited;

  @override
  Widget build(BuildContext context) {
    final artistName = splitArtists(row.artist).first;
    return TrackContextMenu(
      actions: releaseMenuActions(context, row.release, onSaved: onEdited),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.white.withValues(alpha: 0.04),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ReleaseDetailScreen(
                  release: row.release,
                  primaryArtist: artistName,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: Center(child: _RankText(rank: row.rank)),
                ),
                const SizedBox(width: 4),
                TrackCoverPlay(
                  path: context.read<LibraryService>().releaseCover(
                    row.release,
                  ),
                  onPlay: onPlay,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        metaFieldText(row.release.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.figtree(
                          color: AppTheme.paper,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => openArtistPage(context, artistName),
                          child: Text(
                            row.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.figtree(
                              color: AppTheme.paperMuted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        releaseCaption(row.release, row.listens),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.figtree(
                          color: AppTheme.paperMuted.withValues(alpha: 0.72),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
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
    );
  }
}

class _ChartTrackRow extends StatelessWidget {
  const _ChartTrackRow({
    required this.row,
    required this.onPlay,
    required this.onEdit,
  });

  final _ChartRow row;
  final VoidCallback onPlay;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final track = row.entry.track;
    final plays = row.entry.playCount;
    final playing = PlayingTrack.watch(context, track.trackKey);

    return TrackContextMenu(
      actions: standardTrackActions(context, track, onMetadata: onEdit),
      child: Material(
        color: PlayingTrack.surface(playing),
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.white.withValues(alpha: 0.04),
          onTap: onPlay,
          onLongPress: onEdit,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: Center(
                    child: _RankText(rank: row.rank, playing: playing),
                  ),
                ),
                const SizedBox(width: 4),
                TrackCoverPlay(path: track.coverPath, onPlay: onPlay),
                const SizedBox(width: 14),
                Expanded(
                  child: TrackMetaLinks(
                    track: track,
                    titleStyle: GoogleFonts.figtree(
                      color: playing ? PlayingTrack.accent : AppTheme.paper,
                      fontWeight: playing ? FontWeight.w700 : FontWeight.w600,
                      fontSize: 15,
                    ),
                    artistStyle: GoogleFonts.figtree(
                      color: AppTheme.paperMuted,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (plays > 0) ...[
                  const SizedBox(width: 8),
                  _PlaysPill(count: plays, compact: true),
                ],
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  child: Text(
                    formatTrackDuration(track.durationMs),
                    textAlign: TextAlign.right,
                    style: GoogleFonts.figtree(
                      color: AppTheme.paperMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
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

class _RankText extends StatelessWidget {
  const _RankText({required this.rank, this.playing = false});

  final int rank;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final top3 = rank <= 3;
    final top10 = rank <= 10;
    final color = playing
        ? PlayingTrack.accent
        : top3
        ? AppTheme.lime
        : AppTheme.paperMuted;

    return Text(
      '$rank',
      style: GoogleFonts.syne(
        color: color,
        fontWeight: FontWeight.w800,
        fontSize: top10 ? 16 : 14,
        height: 1,
        letterSpacing: -0.3,
      ),
    );
  }
}

class _PlaysPill extends StatelessWidget {
  const _PlaysPill({required this.count, this.compact = false});

  final int count;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: AppTheme.paper.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.paper.withValues(alpha: 0.08)),
      ),
      child: Text(
        '$count',
        style: GoogleFonts.figtree(
          color: AppTheme.mossBright,
          fontSize: compact ? 12 : 13,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
    );
  }
}
