import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/track_key.dart';
import '../models/artist_release.dart';
import '../models/track.dart';
import '../new_releases/artist_links_dialog.dart';
import '../new_releases/models.dart';
import '../new_releases/network_util.dart';
import '../new_releases/release_fetch.dart';
import '../new_releases/source_icons.dart';
import '../new_releases/watchlist_store.dart';
import '../services/action_log.dart';
import '../services/library_service.dart';
import '../services/player_service.dart';
import '../sync/sync_service.dart';
import '../theme/app_theme.dart';
import '../utils/image_pick.dart';
import '../utils/playlist_actions.dart';
import '../widgets/app_bottom_sheet.dart';
import '../widgets/cover_image.dart';
import '../widgets/listen_actions.dart';
import '../widgets/playing_track.dart';
import '../widgets/track_cover_play.dart';
import '../widgets/track_overflow_menu.dart';
import '../widgets/track_meta_links.dart';
import '../widgets/verified_badge.dart';
import 'release_detail_screen.dart';
import 'release_metadata_editor_screen.dart';

/// Artist / producer detail page.
class ArtistDetailScreen extends StatefulWidget {
  const ArtistDetailScreen({
    super.key,
    required this.artist,
    required this.tracks,
    required this.playCount,
    required this.chartRank,
    required this.trackPlayCounts,
    this.byProducer = false,
  });

  final String artist;
  final List<Track> tracks;
  final int playCount;
  final int chartRank;
  final Map<String, int> trackPlayCounts;
  final bool byProducer;

  @override
  State<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends State<ArtistDetailScreen> {
  WatchlistStore? _watchStore;
  List<WatchedArtist> _watchlist = const [];
  WatchedArtist? _watchEntry;
  bool _watchBusy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.byProducer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadWatchEntry();
      });
    }
  }

  Future<void> _loadWatchEntry() async {
    try {
      final paths = context.read<LibraryService>().paths;
      final store = WatchlistStore.inDataDir(paths.dataDir);
      final list = await store.load();
      if (!mounted) return;
      setState(() {
        _watchStore = store;
        _watchlist = list;
        _watchEntry = WatchlistStore.findByName(list, widget.artist);
      });
    } catch (_) {
      // Watchlist is optional for the detail page.
    }
  }

  Future<void> _persistWatchlist(List<WatchedArtist> next) async {
    final store = _watchStore;
    if (store == null) return;
    await store.save(next);
    if (!mounted) return;
    context.read<SyncService>().markArtistLinksDirty();
    setState(() {
      _watchlist = next;
      _watchEntry = WatchlistStore.findByName(next, widget.artist);
    });
  }

  Future<void> _editLinks() async {
    final current = _watchEntry;
    final draft = await showArtistLinksDialog(
      context,
      title: 'Редактировать ссылки',
      yandexUrl: current?.yandexUrl,
      spotifyUrl: current?.spotifyUrl,
      youtubeMusicUrl: current?.youtubeMusicUrl,
    );
    if (draft == null || !mounted) return;

    final base =
        current ??
        WatchedArtist.linksOnly(name: widget.artist, tracked: false);
    final updated = base.copyWith(
      name: widget.artist,
      yandexUrl: draft.yandexUrl.isEmpty ? null : draft.yandexUrl,
      clearYandexUrl: draft.yandexUrl.isEmpty,
      spotifyUrl: draft.spotifyUrl.isEmpty ? null : draft.spotifyUrl,
      clearSpotifyUrl: draft.spotifyUrl.isEmpty,
      youtubeMusicUrl:
          draft.youtubeMusicUrl.isEmpty ? null : draft.youtubeMusicUrl,
      clearYoutubeMusicUrl: draft.youtubeMusicUrl.isEmpty,
      linksUpdatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    final next = WatchlistStore.upsert(_watchlist, updated);
    await _persistWatchlist(next);
    ActionLog.record(
      'artist.links.save',
      subject: 'artist=${widget.artist}',
      detail:
          'ym=${updated.yandexUrl != null} sp=${updated.spotifyUrl != null} '
          'ytm=${updated.youtubeMusicUrl != null}',
    );
  }

  Future<void> _setTracked(bool tracked) async {
    if (_watchBusy) return;
    var entry = _watchEntry;
    if (tracked) {
      if (entry == null || !entry.hasAnyLink) {
        await _editLinks();
        entry = _watchEntry;
        if (entry == null || !entry.hasAnyLink) return;
      }
      var current = entry;
      setState(() => _watchBusy = true);
      try {
        final fetch = ReleaseFetch();
        try {
          final release = await fetch.fetchNewest(
            yandexUrl: current.yandexUrl,
            spotifyUrl: current.spotifyUrl,
            youtubeMusicUrl: current.youtubeMusicUrl,
          );
          final now = DateTime.now().toUtc().millisecondsSinceEpoch;
          current = current.copyWith(
            tracked: true,
            linksUpdatedAtMs: now,
            source: release.source,
            releaseTitle: release.title,
            releaseType: release.typeLabel,
            releaseDate: release.dateLabel,
            releaseDateMs: release.releaseDateMs,
            coverUrl: release.coverUrl,
            fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
            releaseUrl: release.releaseUrl,
            youtubeMusicUrl:
                release.source == ReleaseSource.youtubeMusic
                ? release.artistUrl
                : null,
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(formatReleaseError(e))),
            );
          }
          current = current.copyWith(
            tracked: true,
            linksUpdatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          );
        } finally {
          fetch.close();
        }
        await _persistWatchlist(WatchlistStore.upsert(_watchlist, current));
        ActionLog.record(
          'artist.track.on',
          subject: 'artist=${widget.artist}',
        );
      } finally {
        if (mounted) setState(() => _watchBusy = false);
      }
      return;
    }

    if (entry == null) return;
    final updated = entry.copyWith(
      tracked: false,
      linksUpdatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    await _persistWatchlist(WatchlistStore.upsert(_watchlist, updated));
    ActionLog.record('artist.track.off', subject: 'artist=${widget.artist}');
  }

  Future<void> _openWatchLink(String? url) async {
    final raw = url?.trim() ?? '';
    if (raw.isEmpty) return;
    try {
      final uri = Uri.parse(raw);
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось открыть ссылку')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось открыть ссылку: $e')),
      );
    }
  }

  List<Track> _liveTracks(LibraryService library) {
    final want = widget.artist.toLowerCase();
    final live = library.catalogTracks
        .where(
          (t) => widget.byProducer
              ? producerNames(t.producer).any(
                  (name) =>
                      library.producerCardName(name).toLowerCase() == want,
                )
              : t.artists.any(
                  (name) => library.artistCardName(name).toLowerCase() == want,
                ),
        )
        .toList(growable: false);
    if (live.isNotEmpty) return live;
    return widget.tracks;
  }

  List<_ProducerCollab> _collaborations(
    LibraryService library,
    List<Track> tracks,
  ) {
    final grouped = <String, List<Track>>{};
    final labels = <String, String>{};
    for (final track in tracks) {
      final seen = <String>{};
      for (final name in track.artists) {
        final card = library.artistCardName(name).trim();
        final key = card.toLowerCase();
        if (key.isEmpty || key == 'unknown' || !seen.add(key)) {
          continue;
        }
        labels.putIfAbsent(key, () => card);
        final bucket = grouped.putIfAbsent(key, () => []);
        if (!bucket.any((existing) => existing.trackKey == track.trackKey)) {
          bucket.add(track);
        }
      }
    }

    final collabs = <_ProducerCollab>[];
    for (final entry in grouped.entries) {
      final artist = labels[entry.key]!;
      final list = _popularOf(entry.value);
      String? cover = library.artistPhotoPath(artist);
      if (cover == null) {
        for (final track in list) {
          final path = track.coverPath;
          if (path != null && path.isNotEmpty) {
            cover = path;
            break;
          }
        }
      }
      collabs.add(
        _ProducerCollab(artist: artist, tracks: list, coverPath: cover),
      );
    }
    collabs.sort((a, b) {
      final byCount = b.tracks.length.compareTo(a.tracks.length);
      if (byCount != 0) return byCount;
      return a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    });
    return collabs;
  }

  void _openCollab(BuildContext context, _ProducerCollab collab) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ArtistAllTracksScreen(
          artist: collab.artist,
          title: collab.artist,
          tracks: collab.tracks,
          trackPlayCounts: widget.trackPlayCounts,
        ),
      ),
    );
  }

  List<Track> _popularOf(List<Track> tracks) {
    return List<Track>.from(tracks)..sort((a, b) {
      final ca = widget.trackPlayCounts[a.trackKey] ?? 0;
      final cb = widget.trackPlayCounts[b.trackKey] ?? 0;
      if (cb != ca) return cb.compareTo(ca);
      return a.displayTitle.toLowerCase().compareTo(
        b.displayTitle.toLowerCase(),
      );
    });
  }

  String? _resolvePhoto(LibraryService library, List<Track> popular) {
    final custom = library.artistPhotoPath(widget.artist);
    if (custom != null) return custom;
    for (final t in popular) {
      final p = t.coverPath;
      if (p != null && File(p).existsSync()) return p;
    }
    return null;
  }

  Future<void> _mergePerson(BuildContext context) async {
    final library = context.read<LibraryService>();
    final producers = widget.byProducer;
    final grouped = producers
        ? library.tracksByProducer()
        : library.tracksByArtist();
    final others =
        grouped.keys
            .where((n) => n.toLowerCase() != widget.artist.toLowerCase())
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (others.isEmpty) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            producers
                ? 'Нет других продюсеров для объединения'
                : 'Нет других артистов для объединения',
            style: GoogleFonts.figtree(fontWeight: FontWeight.w600),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppTheme.inkLift,
        ),
      );
      return;
    }

    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.inkLift,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => _MergeArtistSheet(
        currentArtist: widget.artist,
        candidates: others,
        producers: producers,
      ),
    );
    if (selected == null || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.inkLift,
        title: Text(
          producers ? 'Объединить продюсеров?' : 'Объединить артистов?',
          style: GoogleFonts.syne(
            color: AppTheme.paper,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          '«$selected» попадёт на карточку «${widget.artist}». '
          'В треках останется исходное имя. '
          'Поиск найдёт и старое, и новое название.',
          style: GoogleFonts.figtree(color: AppTheme.paperMuted, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Отмена',
              style: GoogleFonts.figtree(color: AppTheme.paperMuted),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Объединить',
              style: GoogleFonts.figtree(
                color: AppTheme.lime,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    if (producers) {
      await library.mergeProducers(into: widget.artist, from: selected);
    } else {
      await library.mergeArtists(into: widget.artist, from: selected);
    }
    if (!context.mounted) return;

    final byArtist = producers
        ? library.tracksByProducer()
        : library.tracksByArtist();
    var tracks = <Track>[];
    for (final e in byArtist.entries) {
      if (e.key.toLowerCase() == widget.artist.toLowerCase()) {
        tracks = e.value;
        break;
      }
    }
    final counts = await library.playCountsAllTime();
    if (!context.mounted) return;

    final plays = tracks.fold<int>(
      0,
      (sum, t) => sum + (counts[t.trackKey] ?? 0),
    );

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ArtistDetailScreen(
          artist: widget.artist,
          tracks: tracks,
          playCount: plays,
          chartRank: widget.chartRank,
          trackPlayCounts: counts,
          byProducer: widget.byProducer,
        ),
      ),
    );
  }

  Future<void> _pickPhoto(BuildContext context) async {
    final source = await showAppBottomSheet<String>(
      context: context,
      title: 'Загрузить фото',
      buildChildren: (sheetCtx) => [
        SheetRow(
          title: 'С устройства',
          subtitle: 'Файл с диска',
          leadingIcon: Icons.photo_library_outlined,
          onTap: () => Navigator.pop(sheetCtx, 'device'),
        ),
        SheetRow(
          title: 'По ссылке',
          subtitle: 'Скачать изображение из интернета',
          leadingIcon: Icons.link_rounded,
          onTap: () => Navigator.pop(sheetCtx, 'url'),
        ),
      ],
    );
    if (source == null || !context.mounted) return;

    final library = context.read<LibraryService>();
    Uint8List? bytes;
    if (source == 'device') {
      bytes = await pickImageBytes();
    } else if (source == 'url') {
      final url = await _askImageUrl(context);
      if (url == null || url.trim().isEmpty || !context.mounted) return;
      bytes = await downloadImageBytes(url);
      if (bytes == null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Не удалось загрузить изображение по ссылке',
              style: GoogleFonts.figtree(fontWeight: FontWeight.w600),
            ),
            behavior: SnackBarBehavior.floating,
            backgroundColor: AppTheme.inkLift,
          ),
        );
        return;
      }
    }
    if (bytes == null || !context.mounted) return;
    await library.setArtistPhoto(widget.artist, bytes);
  }

  Future<String?> _askImageUrl(BuildContext context) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.inkLift,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          'Ссылка на фото',
          style: GoogleFonts.syne(
            color: AppTheme.paper,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          style: GoogleFonts.figtree(color: AppTheme.paper),
          cursorColor: AppTheme.lime,
          decoration: InputDecoration(
            hintText: 'https://…',
            hintStyle: GoogleFonts.figtree(color: AppTheme.paperMuted),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Отмена',
              style: GoogleFonts.figtree(color: AppTheme.paperMuted),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.lime,
              foregroundColor: AppTheme.ink,
            ),
            child: Text(
              'Загрузить',
              style: GoogleFonts.figtree(
                color: AppTheme.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _clearPhoto(BuildContext context) async {
    await context.read<LibraryService>().clearArtistPhoto(widget.artist);
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    final library = context.watch<LibraryService>();
    final tracks = _liveTracks(library);
    final popular = _popularOf(tracks);
    final collabs = widget.byProducer
        ? _collaborations(library, tracks)
        : const <_ProducerCollab>[];
    final groups = widget.byProducer
        ? null
        : groupArtistReleases(
            artistTracks: tracks,
            libraryTracks: library.catalogTracks,
            isThisArtist: (name) {
              final card = library.artistCardName(name).toLowerCase();
              return card == widget.artist.toLowerCase();
            },
            cardName: library.artistCardName,
          );
    final albums = groups?.albums ?? const <ArtistRelease>[];
    final eps = groups?.eps ?? const <ArtistRelease>[];
    final singles = groups?.singles ?? const <ArtistRelease>[];
    final appearances = groups?.appearances ?? const <ArtistRelease>[];
    final photoPath = _resolvePhoto(library, popular);
    final verifiedCount = tracks.where((t) => t.verified).length;
    final allVerified = tracks.isNotEmpty && verifiedCount == tracks.length;

    return Scaffold(
      backgroundColor: AppTheme.ink,
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            backgroundColor: AppTheme.ink.withValues(alpha: 0.92),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    widget.artist,
                    style: GoogleFonts.syne(fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (allVerified) ...[
                  const SizedBox(width: 8),
                  const VerifiedBadge(verified: true, size: 18),
                ],
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: _Header(
              artist: widget.artist,
              photoPath: photoPath,
              canClearPhoto: library.artistPhotoPath(widget.artist) != null,
              chartRank: widget.chartRank,
              playCount: widget.playCount,
              trackCount: tracks.length,
              verifiedCount: verifiedCount,
              allVerified: allVerified,
              onListen: () => player.playTracks(popular, shuffle: false),
              onShuffle: () => player.playTracks(tracks, shuffle: true),
              onPickPhoto: () => _pickPhoto(context),
              onClearPhoto: () => _clearPhoto(context),
              onMerge: () => _mergePerson(context),
              mergeTooltip: widget.byProducer
                  ? 'Объединить продюсеров'
                  : 'Объединить артистов',
              roleLabel: widget.byProducer ? 'Продюсер' : 'Артист',
              showWatchControls: !widget.byProducer,
              tracked: _watchEntry?.tracked ?? false,
              watchBusy: _watchBusy,
              yandexUrl: _watchEntry?.yandexUrl,
              spotifyUrl: _watchEntry?.spotifyUrl,
              youtubeMusicUrl: _watchEntry?.youtubeMusicUrl,
              onEditLinks: _editLinks,
              onTrackedChanged: _setTracked,
              onOpenLink: _openWatchLink,
            ),
          ),
          if (widget.byProducer) ...[
            if (popular.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Популярные треки',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllTracksScreen(
                          artist: widget.artist,
                          tracks: popular,
                          trackPlayCounts: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final track = popular[index];
                  final plays = library.playCountFor(
                    widget.trackPlayCounts,
                    track.trackKey,
                  );
                  return _PopularTrackRow(
                    index: index + 1,
                    track: track,
                    plays: plays,
                    onTap: () => player.playTracks(popular, startIndex: index),
                  );
                }, childCount: popular.length.clamp(0, 10)),
              ),
            ],
            if (collabs.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: Text(
                    'Нет сотрудничества.',
                    style: GoogleFonts.figtree(color: AppTheme.paperMuted),
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Сотрудничество',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _CollabGridScreen(
                          producer: widget.artist,
                          collabs: collabs,
                          onOpen: (collab) => _openCollab(context, collab),
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: _CollabCarousel(
                  collabs: collabs,
                  onOpen: (collab) => _openCollab(context, collab),
                ),
              ),
            ],
          ] else ...[
            if (popular.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Популярные треки',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllTracksScreen(
                          artist: widget.artist,
                          tracks: popular,
                          trackPlayCounts: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final track = popular[index];
                  final plays = library.playCountFor(
                    widget.trackPlayCounts,
                    track.trackKey,
                  );
                  return _PopularTrackRow(
                    index: index + 1,
                    track: track,
                    plays: plays,
                    onTap: () => player.playTracks(popular, startIndex: index),
                  );
                }, childCount: popular.length.clamp(0, 10)),
              ),
            ],
            if (albums.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Альбомы',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllReleasesScreen(
                          artist: widget.artist,
                          section: _ReleaseSection.albums,
                          playCountsByKey: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: _ReleaseCarousel(
                  releases: albums,
                  artist: widget.artist,
                  playCountsByKey: widget.trackPlayCounts,
                ),
              ),
            ],
            if (eps.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'EP',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllReleasesScreen(
                          artist: widget.artist,
                          section: _ReleaseSection.eps,
                          playCountsByKey: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: _ReleaseCarousel(
                  releases: eps,
                  artist: widget.artist,
                  playCountsByKey: widget.trackPlayCounts,
                ),
              ),
            ],
            if (singles.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Синглы',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllReleasesScreen(
                          artist: widget.artist,
                          section: _ReleaseSection.singles,
                          playCountsByKey: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: _ReleaseCarousel(
                  releases: singles,
                  artist: widget.artist,
                  playCountsByKey: widget.trackPlayCounts,
                ),
              ),
            ],
            if (appearances.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(
                child: _SectionTitle(
                  title: 'Участие в релизах',
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ArtistAllReleasesScreen(
                          artist: widget.artist,
                          section: _ReleaseSection.appearances,
                          playCountsByKey: widget.trackPlayCounts,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: _ReleaseCarousel(
                  releases: appearances,
                  artist: widget.artist,
                  playCountsByKey: widget.trackPlayCounts,
                ),
              ),
            ],
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 48)),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.artist,
    required this.photoPath,
    required this.canClearPhoto,
    required this.chartRank,
    required this.playCount,
    required this.trackCount,
    required this.verifiedCount,
    required this.allVerified,
    required this.onListen,
    required this.onShuffle,
    required this.onPickPhoto,
    required this.onClearPhoto,
    this.onMerge,
    this.mergeTooltip = 'Объединить артистов',
    this.roleLabel = 'Артист',
    this.showWatchControls = false,
    this.tracked = false,
    this.watchBusy = false,
    this.yandexUrl,
    this.spotifyUrl,
    this.youtubeMusicUrl,
    this.onEditLinks,
    this.onTrackedChanged,
    this.onOpenLink,
  });

  final String artist;
  final String? photoPath;
  final bool canClearPhoto;
  final int chartRank;
  final int playCount;
  final int trackCount;
  final int verifiedCount;
  final bool allVerified;
  final VoidCallback onListen;
  final VoidCallback onShuffle;
  final VoidCallback onPickPhoto;
  final VoidCallback onClearPhoto;
  final VoidCallback? onMerge;
  final String mergeTooltip;
  final String roleLabel;
  final bool showWatchControls;
  final bool tracked;
  final bool watchBusy;
  final String? yandexUrl;
  final String? spotifyUrl;
  final String? youtubeMusicUrl;
  final VoidCallback? onEditLinks;
  final ValueChanged<bool>? onTrackedChanged;
  final ValueChanged<String?>? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final photoSize = wide ? 208.0 : 156.0;
    final playsLabel = playCount > 0
        ? '${NumberFormat.compact(locale: 'ru').format(playCount)} прослушиваний'
        : 'Нет прослушиваний';

    final photo = Stack(
      clipBehavior: Clip.none,
      children: [
        _ArtistPhoto(path: photoPath, size: photoSize),
        Positioned(
          top: 6,
          right: 6,
          child: _HeaderOverflowMenu(
            canClearPhoto: canClearPhoto,
            mergeTooltip: mergeTooltip,
            onPickPhoto: onPickPhoto,
            onClearPhoto: onClearPhoto,
            onMerge: onMerge,
            onEditLinks: showWatchControls ? onEditLinks : null,
          ),
        ),
      ],
    );

    final linkButtons = <Widget>[
      if ((yandexUrl ?? '').trim().isNotEmpty)
        SourceLinkButton(
          source: ReleaseSource.yandex,
          onPressed: () => onOpenLink?.call(yandexUrl),
        ),
      if ((spotifyUrl ?? '').trim().isNotEmpty)
        SourceLinkButton(
          source: ReleaseSource.spotify,
          onPressed: () => onOpenLink?.call(spotifyUrl),
        ),
      if ((youtubeMusicUrl ?? '').trim().isNotEmpty)
        SourceLinkButton(
          source: ReleaseSource.youtubeMusic,
          onPressed: () => onOpenLink?.call(youtubeMusicUrl),
        ),
    ];

    final rolePill = DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.lime.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.lime.withValues(alpha: 0.28)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Text(
          roleLabel.toUpperCase(),
          style: GoogleFonts.figtree(
            color: AppTheme.lime,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            height: 1,
          ),
        ),
      ),
    );

    final info = Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        rolePill,
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: wide
              ? MainAxisAlignment.start
              : MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                artist,
                textAlign: wide ? TextAlign.left : TextAlign.center,
                style: GoogleFonts.syne(
                  color: AppTheme.paper,
                  fontSize: wide ? 48 : 34,
                  fontWeight: FontWeight.w800,
                  height: 0.98,
                  letterSpacing: -1.4,
                ),
              ),
            ),
            if (allVerified) ...[
              const SizedBox(width: 12),
              VerifiedBadge(verified: true, size: wide ? 30 : 24),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            _MetaChip(
              icon: Icons.graphic_eq_rounded,
              text: playsLabel,
              accent: true,
            ),
            _MetaChip(
              icon: Icons.music_note_rounded,
              text: '$trackCount треков',
            ),
            if (chartRank > 0)
              _MetaChip(
                icon: Icons.emoji_events_rounded,
                text: '$chartRank в топе',
              ),
            if (verifiedCount > 0)
              _MetaChip(
                icon: Icons.verified_rounded,
                text: allVerified
                    ? 'Все проверены'
                    : '$verifiedCount / $trackCount проверены',
              ),
          ],
        ),
        if (showWatchControls) ...[
          const SizedBox(height: 18),
          Wrap(
            alignment: wide ? WrapAlignment.start : WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 14,
            runSpacing: 10,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Отслеживать',
                    style: GoogleFonts.figtree(
                      color: AppTheme.paper,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 32,
                    child: Switch.adaptive(
                      value: tracked,
                      onChanged: watchBusy ? null : onTrackedChanged,
                      activeThumbColor: AppTheme.ink,
                      activeTrackColor: AppTheme.lime,
                    ),
                  ),
                  if (watchBusy) ...[
                    const SizedBox(width: 10),
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.lime,
                      ),
                    ),
                  ],
                ],
              ),
              if (linkButtons.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < linkButtons.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      linkButtons[i],
                    ],
                  ],
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        ListenActions(onListen: onListen, onShuffle: onShuffle, center: !wide),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(AppTheme.inkLift, AppTheme.moss, 0.22)!,
              AppTheme.inkLift,
              Color.lerp(AppTheme.inkLift, AppTheme.lime, 0.14)!,
            ],
            stops: const [0.0, 0.52, 1.0],
          ),
          border: Border.all(color: AppTheme.paper.withValues(alpha: 0.08)),
          boxShadow: [
            BoxShadow(
              color: AppTheme.moss.withValues(alpha: 0.16),
              blurRadius: 36,
              offset: const Offset(0, 18),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Stack(
            children: [
              Positioned(
                right: -60,
                top: -70,
                child: IgnorePointer(
                  child: Container(
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          AppTheme.mossBright.withValues(alpha: 0.28),
                          AppTheme.mossBright.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: wide ? 180 : -40,
                bottom: -90,
                child: IgnorePointer(
                  child: Container(
                    width: 260,
                    height: 260,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          AppTheme.lime.withValues(alpha: 0.16),
                          AppTheme.lime.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  wide ? 28 : 22,
                  wide ? 30 : 24,
                  wide ? 28 : 22,
                  wide ? 30 : 24,
                ),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          photo,
                          const SizedBox(width: 32),
                          Expanded(child: info),
                        ],
                      )
                    : Column(
                        children: [photo, const SizedBox(height: 22), info],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _HeaderMenuAction { pickPhoto, merge, clearPhoto, editLinks }

class _HeaderOverflowMenu extends StatelessWidget {
  const _HeaderOverflowMenu({
    required this.canClearPhoto,
    required this.mergeTooltip,
    required this.onPickPhoto,
    required this.onClearPhoto,
    this.onMerge,
    this.onEditLinks,
  });

  final bool canClearPhoto;
  final String mergeTooltip;
  final VoidCallback onPickPhoto;
  final VoidCallback onClearPhoto;
  final VoidCallback? onMerge;
  final VoidCallback? onEditLinks;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.inkLift.withValues(alpha: 0.92),
      shape: CircleBorder(
        side: BorderSide(color: AppTheme.paper.withValues(alpha: 0.12)),
      ),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<_HeaderMenuAction>(
        tooltip: 'Ещё',
        color: AppTheme.inkLift,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        offset: const Offset(0, 44),
        padding: EdgeInsets.zero,
        onSelected: (action) {
          switch (action) {
            case _HeaderMenuAction.pickPhoto:
              onPickPhoto();
            case _HeaderMenuAction.merge:
              onMerge?.call();
            case _HeaderMenuAction.clearPhoto:
              onClearPhoto();
            case _HeaderMenuAction.editLinks:
              onEditLinks?.call();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: _HeaderMenuAction.pickPhoto,
            child: _HeaderMenuRow(
              icon: Icons.image_outlined,
              label: 'Загрузить фото',
            ),
          ),
          if (onEditLinks != null)
            const PopupMenuItem(
              value: _HeaderMenuAction.editLinks,
              child: _HeaderMenuRow(
                icon: Icons.link_rounded,
                label: 'Редактировать ссылки',
              ),
            ),
          if (onMerge != null)
            PopupMenuItem(
              value: _HeaderMenuAction.merge,
              child: _HeaderMenuRow(
                icon: Icons.merge_type_rounded,
                label: mergeTooltip.startsWith('Объединить')
                    ? 'Объединить'
                    : mergeTooltip,
              ),
            ),
          if (canClearPhoto)
            const PopupMenuItem(
              value: _HeaderMenuAction.clearPhoto,
              child: _HeaderMenuRow(
                icon: Icons.delete_outline,
                label: 'Удалить фото',
              ),
            ),
        ],
        child: const SizedBox(
          width: 40,
          height: 40,
          child: Icon(Icons.more_horiz_rounded, size: 22),
        ),
      ),
    );
  }
}

class _HeaderMenuRow extends StatelessWidget {
  const _HeaderMenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppTheme.paper),
        const SizedBox(width: 12),
        Text(
          label,
          style: GoogleFonts.figtree(
            color: AppTheme.paper,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ArtistPhoto extends StatelessWidget {
  const _ArtistPhoto({required this.path, required this.size});

  final String? path;
  final double size;

  @override
  Widget build(BuildContext context) {
    final file = path != null && File(path!).existsSync() ? File(path!) : null;
    final image = file == null
        ? ColoredBox(
            color: Color.lerp(AppTheme.ink, AppTheme.inkLift, 0.7)!,
            child: Icon(
              Icons.person_rounded,
              size: size * 0.42,
              color: AppTheme.mossBright,
            ),
          )
        : fileCover(
            context,
            file.path,
            logicalSize: size,
            filterQuality: FilterQuality.high,
          );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => _showArtistPhoto(context, file),
        child: Container(
          width: size,
          height: size,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const SweepGradient(
              colors: [
                AppTheme.moss,
                AppTheme.mossBright,
                AppTheme.lime,
                AppTheme.moss,
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: AppTheme.moss.withValues(alpha: 0.35),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 22,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.ink, width: 3),
            ),
            child: ClipOval(child: image),
          ),
        ),
      ),
    );
  }
}

void _showArtistPhoto(BuildContext context, File? file) {
  final side = MediaQuery.sizeOf(context).shortestSide * 0.72;
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.82),
    builder: (context) {
      return GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: SizedBox(
              width: side,
              height: side,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: ColoredBox(
                  color: AppTheme.inkLift,
                  child: file == null
                      ? const Icon(
                          Icons.person,
                          size: 120,
                          color: AppTheme.mossBright,
                        )
                      : InteractiveViewer(
                          child: SizedBox(
                            width: side,
                            height: side,
                            child: Image.file(file, fit: BoxFit.contain),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    required this.icon,
    required this.text,
    this.accent = false,
  });

  final IconData icon;
  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ? AppTheme.mossBright : AppTheme.paperMuted;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.ink.withValues(alpha: accent ? 0.42 : 0.28),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent
              ? AppTheme.mossBright.withValues(alpha: 0.35)
              : AppTheme.paper.withValues(alpha: 0.1),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 7),
            Text(
              text,
              style: GoogleFonts.figtree(
                color: accent ? AppTheme.paper : AppTheme.paperMuted,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.onTap});

  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 10),
      child: InkWell(
        mouseCursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onTap: onTap,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        splashColor: Colors.transparent,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        child: Row(
          children: [
            Text(
              title,
              style: GoogleFonts.syne(
                color: AppTheme.paper,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: AppTheme.paperMuted),
            ],
          ],
        ),
      ),
    );
  }
}

class _PopularTrackRow extends StatelessWidget {
  const _PopularTrackRow({
    required this.index,
    required this.track,
    required this.plays,
    required this.onTap,
  });

  final int index;
  final Track track;
  final int plays;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final playing = PlayingTrack.watch(context, track.trackKey);
    return TrackContextMenu(
      actions: standardTrackActions(context, track),
      child: Material(
        color: PlayingTrack.surface(playing),
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '$index',
                    style: GoogleFonts.figtree(
                      color: playing
                          ? PlayingTrack.accent
                          : AppTheme.paperMuted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TrackCoverPlay(path: track.coverPath, onPlay: onTap),
                const SizedBox(width: 14),
                Expanded(
                  child: TrackMetaLinks(
                    track: track,
                    titleStyle: GoogleFonts.figtree(
                      color: PlayingTrack.titleColor(playing),
                      fontSize: 15,
                      fontWeight: PlayingTrack.titleWeight(playing),
                    ),
                    artistStyle: GoogleFonts.figtree(
                      color: AppTheme.paperMuted,
                      fontSize: 13,
                    ),
                  ),
                ),
                Text(
                  plays > 0
                      ? NumberFormat.compact(locale: 'ru').format(plays)
                      : '—',
                  style: GoogleFonts.figtree(
                    color: AppTheme.paperMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => addTrackToPlaylist(context, track),
                  icon: const Icon(
                    Icons.queue_music_rounded,
                    color: AppTheme.paperMuted,
                    size: 22,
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

class _ProducerCollab {
  const _ProducerCollab({
    required this.artist,
    required this.tracks,
    this.coverPath,
  });

  final String artist;
  final List<Track> tracks;
  final String? coverPath;
}

class _CollabCarousel extends StatefulWidget {
  const _CollabCarousel({required this.collabs, required this.onOpen});

  final List<_ProducerCollab> collabs;
  final ValueChanged<_ProducerCollab> onOpen;

  @override
  State<_CollabCarousel> createState() => _CollabCarouselState();
}

class _CollabCarouselState extends State<_CollabCarousel> {
  final _controller = ScrollController();
  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void didUpdateWidget(covariant _CollabCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_syncArrows);
    _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final back = pos.pixels > 4;
    final forward = pos.pixels < pos.maxScrollExtent - 4;
    if (back != _canBack || forward != _canForward) {
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    }
  }

  void _page(bool forward) {
    if (!_controller.hasClients) return;
    final delta = forward ? 320.0 : -320.0;
    final target = (_controller.offset + delta).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    const coverSize = 148.0;
    final arrowTop = (coverSize - 40) / 2;
    return SizedBox(
      height: 236,
      child: Stack(
        children: [
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _syncArrows();
              return false;
            },
            child: ListView.separated(
              controller: _controller,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 24),
              scrollDirection: Axis.horizontal,
              itemCount: widget.collabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final collab = widget.collabs[index];
                return _CollabCard(
                  collab: collab,
                  onTap: () => widget.onOpen(collab),
                );
              },
            ),
          ),
          if (_canBack)
            Positioned(
              left: 4,
              top: arrowTop,
              child: _CarouselArrow(
                forward: false,
                onPressed: () => _page(false),
              ),
            ),
          if (_canForward)
            Positioned(
              right: 4,
              top: arrowTop,
              child: _CarouselArrow(
                forward: true,
                onPressed: () => _page(true),
              ),
            ),
        ],
      ),
    );
  }
}

class _CollabCard extends StatelessWidget {
  const _CollabCard({
    required this.collab,
    required this.onTap,
    this.width = 148,
  });

  final _ProducerCollab collab;
  final VoidCallback onTap;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final path = collab.coverPath;
    Widget cover = const ColoredBox(
      color: AppTheme.inkLift,
      child: Icon(Icons.person_rounded, color: AppTheme.mossBright, size: 40),
    );
    if (path != null && File(path).existsSync()) {
      cover = fileCover(context, path, logicalSize: width ?? 148);
    }

    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(aspectRatio: 1, child: cover),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              collab.artist,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.figtree(
                color: AppTheme.paper,
                fontWeight: FontWeight.w700,
                fontSize: 13,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Плейлист',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.figtree(
                color: AppTheme.paperMuted,
                fontSize: 12,
              ),
            ),
            Text(
              _trackCountLabel(collab.tracks.length),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.figtree(
                color: AppTheme.paperMuted,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollabGridScreen extends StatelessWidget {
  const _CollabGridScreen({
    required this.producer,
    required this.collabs,
    required this.onOpen,
  });

  final String producer;
  final List<_ProducerCollab> collabs;
  final ValueChanged<_ProducerCollab> onOpen;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.ink,
      appBar: AppBar(
        backgroundColor: AppTheme.ink,
        title: Text(
          'Сотрудничество $producer',
          style: GoogleFonts.syne(fontWeight: FontWeight.w700),
        ),
      ),
      body: GridView.builder(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 48),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 180,
          mainAxisSpacing: 18,
          crossAxisSpacing: 14,
          childAspectRatio: 0.62,
        ),
        itemCount: collabs.length,
        itemBuilder: (context, index) {
          final collab = collabs[index];
          return _CollabCard(
            collab: collab,
            width: null,
            onTap: () => onOpen(collab),
          );
        },
      ),
    );
  }
}

String _trackCountLabel(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count трек';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$count трека';
  }
  return '$count треков';
}

class _ReleaseCarousel extends StatefulWidget {
  const _ReleaseCarousel({
    required this.releases,
    required this.artist,
    required this.playCountsByKey,
  });

  final List<ArtistRelease> releases;
  final String artist;
  final Map<String, int> playCountsByKey;

  @override
  State<_ReleaseCarousel> createState() => _ReleaseCarouselState();
}

class _ReleaseCarouselState extends State<_ReleaseCarousel> {
  final _controller = ScrollController();
  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_syncArrows);
    _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final back = pos.pixels > 4;
    final forward = pos.pixels < pos.maxScrollExtent - 4;
    if (back != _canBack || forward != _canForward) {
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    }
  }

  void _page(bool forward) {
    if (!_controller.hasClients) return;
    final delta = forward ? 320.0 : -320.0;
    final target = (_controller.offset + delta).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  static const _coverSize = 148.0;
  static const _arrowSize = 40.0;

  @override
  Widget build(BuildContext context) {
    // Center arrows on the cover, not the full card (cover + captions).
    final arrowTop = (_coverSize - _arrowSize) / 2;

    return SizedBox(
      height: 252,
      child: Stack(
        children: [
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _syncArrows();
              return false;
            },
            child: ListView.separated(
              controller: _controller,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 24),
              scrollDirection: Axis.horizontal,
              itemCount: widget.releases.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final release = widget.releases[index];
                final credit = _releaseArtistLine(release, widget.artist);
                return _ReleaseCard(
                  release: release,
                  artist: credit,
                  listenCount: releaseListenCount(
                    release,
                    widget.playCountsByKey,
                  ),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ReleaseDetailScreen(
                          release: release,
                          primaryArtist: credit,
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_canBack)
            Positioned(
              left: 4,
              top: arrowTop,
              child: _CarouselArrow(
                forward: false,
                onPressed: () => _page(false),
              ),
            ),
          if (_canForward)
            Positioned(
              right: 4,
              top: arrowTop,
              child: _CarouselArrow(
                forward: true,
                onPressed: () => _page(true),
              ),
            ),
        ],
      ),
    );
  }
}

class _CarouselArrow extends StatelessWidget {
  const _CarouselArrow({required this.forward, required this.onPressed});

  final bool forward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // const Icon keeps glyphs through release icon tree-shaking.
    final icon = forward
        ? const Icon(
            Icons.chevron_right_rounded,
            size: 28,
            color: Color(0xFF1A1A1A),
          )
        : const Icon(
            Icons.chevron_left_rounded,
            size: 28,
            color: Color(0xFF1A1A1A),
          );

    return Material(
      color: Colors.white.withValues(alpha: 0.82),
      shape: const CircleBorder(),
      elevation: 0,
      shadowColor: Colors.transparent,
      child: InkWell(
        customBorder: const CircleBorder(),
        mouseCursor: SystemMouseCursors.click,
        onTap: onPressed,
        hoverColor: Colors.white.withValues(alpha: 0.2),
        splashColor: Colors.white.withValues(alpha: 0.35),
        child: SizedBox(width: 40, height: 40, child: Center(child: icon)),
      ),
    );
  }
}

String _releaseArtistLine(ArtistRelease release, String pageArtist) {
  final names = releaseAlbumArtists(release);
  if (names.isNotEmpty) return names.join(', ');
  final credit = release.credit?.trim();
  if (credit != null && credit.isNotEmpty) return credit;
  return pageArtist;
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({
    required this.release,
    required this.artist,
    required this.onTap,
    this.listenCount = 0,
    this.width = 148,
  });

  final ArtistRelease release;
  final String artist;
  final VoidCallback onTap;
  final int listenCount;

  /// Null expands to the parent (grid cell).
  final double? width;

  @override
  Widget build(BuildContext context) {
    Widget cover = ColoredBox(
      color: AppTheme.inkLift,
      child: const Icon(Icons.album, color: AppTheme.mossBright, size: 40),
    );
    final path = context.read<LibraryService>().releaseCover(release);
    if (path != null && File(path).existsSync()) {
      cover = fileCover(context, path, logicalSize: width ?? 148);
    }

    return TrackContextMenu(
      actions: releaseMenuActions(context, release),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: AspectRatio(aspectRatio: 1, child: cover),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                metaFieldText(release.title),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.figtree(
                  color: AppTheme.paper,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                artist,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.figtree(
                  color: AppTheme.paperMuted,
                  fontSize: 12,
                ),
              ),
              Text(
                releaseCaption(release, listenCount),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.figtree(
                  color: AppTheme.paperMuted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _ReleaseSection { albums, eps, singles, appearances }

/// Full album / single grid for an artist.
///
/// Releases are read from the library on each build, so a metadata edit
/// made from a release opened here shows up when this page is visible again.
class _ArtistAllReleasesScreen extends StatelessWidget {
  const _ArtistAllReleasesScreen({
    required this.artist,
    required this.section,
    required this.playCountsByKey,
  });

  final String artist;
  final _ReleaseSection section;
  final Map<String, int> playCountsByKey;

  String get _sectionTitle {
    switch (section) {
      case _ReleaseSection.albums:
        return 'Альбомы';
      case _ReleaseSection.eps:
        return 'EP';
      case _ReleaseSection.singles:
        return 'Синглы';
      case _ReleaseSection.appearances:
        return 'Участие в релизах';
    }
  }

  List<ArtistRelease> _releases(LibraryService library) {
    final want = artist.toLowerCase();
    final pool = library.catalogTracks;
    final tracks = pool
        .where(
          (track) => track.artists.any(
            (name) => library.artistCardName(name).toLowerCase() == want,
          ),
        )
        .toList(growable: false);
    final groups = groupArtistReleases(
      artistTracks: tracks,
      libraryTracks: pool,
      isThisArtist: (name) =>
          library.artistCardName(name).toLowerCase() == want,
      cardName: library.artistCardName,
    );
    switch (section) {
      case _ReleaseSection.albums:
        return groups.albums;
      case _ReleaseSection.eps:
        return groups.eps;
      case _ReleaseSection.singles:
        return groups.singles;
      case _ReleaseSection.appearances:
        return groups.appearances;
    }
  }

  int _listenCount(LibraryService library, ArtistRelease release) {
    var total = 0;
    for (final track in release.tracks) {
      total += library.playCountFor(playCountsByKey, track.trackKey);
    }
    return total;
  }

  void _open(BuildContext context, ArtistRelease release, String credit) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ReleaseDetailScreen(release: release, primaryArtist: credit),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryService>();
    final releases = _releases(library);
    return Scaffold(
      backgroundColor: AppTheme.ink,
      appBar: AppBar(
        backgroundColor: AppTheme.ink,
        title: Text(
          '$_sectionTitle $artist',
          style: GoogleFonts.syne(fontWeight: FontWeight.w700),
        ),
      ),
      body: GridView.builder(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 48),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 180,
          mainAxisSpacing: 18,
          crossAxisSpacing: 14,
          childAspectRatio: 0.62,
        ),
        itemCount: releases.length,
        itemBuilder: (context, index) {
          final release = releases[index];
          final credit = _releaseArtistLine(release, artist);
          return _ReleaseCard(
            release: release,
            artist: credit,
            width: null,
            listenCount: _listenCount(library, release),
            onTap: () => _open(context, release, credit),
          );
        },
      ),
    );
  }
}

class _MergeArtistSheet extends StatefulWidget {
  const _MergeArtistSheet({
    required this.currentArtist,
    required this.candidates,
    required this.producers,
  });

  final String currentArtist;
  final List<String> candidates;
  final bool producers;

  @override
  State<_MergeArtistSheet> createState() => _MergeArtistSheetState();
}

class _MergeArtistSheetState extends State<_MergeArtistSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.candidates
        : widget.candidates.where((n) => n.toLowerCase().contains(q)).toList();
    final height = MediaQuery.sizeOf(context).height * 0.7;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Объединить с «${widget.currentArtist}»',
                style: GoogleFonts.syne(
                  color: AppTheme.paper,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                widget.producers
                    ? 'Выберите продюсера, которого нужно добавить на эту карточку. '
                          'Имена в треках не меняются.'
                    : 'Выберите артиста, которого нужно добавить на эту карточку. '
                          'Имена в треках не меняются.',
                style: GoogleFonts.figtree(
                  color: AppTheme.paperMuted,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                style: GoogleFonts.figtree(color: AppTheme.paper),
                decoration: InputDecoration(
                  hintText: widget.producers
                      ? 'Поиск продюсера'
                      : 'Поиск артиста',
                  hintStyle: GoogleFonts.figtree(color: AppTheme.paperMuted),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: AppTheme.paperMuted.withValues(alpha: 0.9),
                  ),
                  filled: true,
                  fillColor: AppTheme.ink.withValues(alpha: 0.45),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено',
                        style: GoogleFonts.figtree(color: AppTheme.paperMuted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final name = filtered[index];
                        return ListTile(
                          title: Text(
                            name,
                            style: GoogleFonts.figtree(
                              color: AppTheme.paper,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onTap: () => Navigator.pop(context, name),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full track list for an artist (from «Популярные треки»).
class _ArtistAllTracksScreen extends StatelessWidget {
  const _ArtistAllTracksScreen({
    required this.artist,
    required this.tracks,
    required this.trackPlayCounts,
    this.title = 'Все треки',
  });

  final String artist;
  final List<Track> tracks;
  final Map<String, int> trackPlayCounts;
  final String title;

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    final library = context.watch<LibraryService>();
    final live = [for (final track in tracks) library.resolveTrack(track)];

    return Scaffold(
      backgroundColor: AppTheme.ink,
      appBar: AppBar(
        backgroundColor: AppTheme.ink,
        title: Text(
          title,
          style: GoogleFonts.syne(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Слушать',
            onPressed: live.isEmpty
                ? null
                : () => player.playTracks(live, shuffle: false),
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 48),
        itemCount: live.length,
        itemBuilder: (context, index) {
          final source = tracks[index];
          final track = live[index];
          final plays =
              trackPlayCounts[track.trackKey] ??
              trackPlayCounts[source.trackKey] ??
              0;
          return _PopularTrackRow(
            index: index + 1,
            track: track,
            plays: plays,
            onTap: () => player.playTracks(live, startIndex: index),
          );
        },
      ),
    );
  }
}
