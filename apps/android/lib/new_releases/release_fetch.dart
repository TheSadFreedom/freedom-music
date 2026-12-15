import 'models.dart';
import 'spotify_client.dart';
import 'ym_client.dart';
import 'youtube_music_client.dart';

enum DetectedSource { yandex, spotify, youtubeMusic, unknown }

DetectedSource detectSource(String rawUrl) {
  if (YmClient.parseArtistId(rawUrl) != null) return DetectedSource.yandex;
  if (SpotifyClient.parseArtistId(rawUrl) != null) {
    return DetectedSource.spotify;
  }
  if (YoutubeMusicClient.isYoutubeMusicUrl(rawUrl)) {
    return DetectedSource.youtubeMusic;
  }
  return DetectedSource.unknown;
}

class ReleaseFetch {
  ReleaseFetch({
    YmClient? ym,
    SpotifyClient? spotify,
    YoutubeMusicClient? youtubeMusic,
  }) : _ym = ym ?? YmClient(),
       _spotify = spotify ?? SpotifyClient(),
       _youtubeMusic = youtubeMusic ?? YoutubeMusicClient();

  final YmClient _ym;
  final SpotifyClient _spotify;
  final YoutubeMusicClient _youtubeMusic;

  Future<LatestRelease> fetch(String rawUrl) async {
    switch (detectSource(rawUrl)) {
      case DetectedSource.yandex:
        return _ym.fetchLatestRelease(rawUrl);
      case DetectedSource.spotify:
        return _spotify.fetchLatestRelease(rawUrl);
      case DetectedSource.youtubeMusic:
        return _youtubeMusic.fetchLatestRelease(rawUrl);
      case DetectedSource.unknown:
        throw StateError(
          'Нужна ссылка music.yandex.ru/artist/…, '
          'open.spotify.com/artist/… или '
          'music.youtube.com/channel/… / @…',
        );
    }
  }

  /// Fetches from all provided links and returns the newest release.
  Future<LatestRelease> fetchNewest({
    String? yandexUrl,
    String? spotifyUrl,
    String? youtubeMusicUrl,
  }) async {
    final ym = yandexUrl?.trim() ?? '';
    final sp = spotifyUrl?.trim() ?? '';
    final yt = youtubeMusicUrl?.trim() ?? '';
    if (ym.isEmpty && sp.isEmpty && yt.isEmpty) {
      throw StateError('Укажи хотя бы одну ссылку');
    }
    if (ym.isNotEmpty && detectSource(ym) != DetectedSource.yandex) {
      throw StateError('Неверная ссылка Яндекс Музыки');
    }
    if (sp.isNotEmpty && detectSource(sp) != DetectedSource.spotify) {
      throw StateError('Неверная ссылка Spotify');
    }
    if (yt.isNotEmpty && detectSource(yt) != DetectedSource.youtubeMusic) {
      throw StateError('Неверная ссылка YouTube Music');
    }

    final urls = <String>[
      if (ym.isNotEmpty) ym,
      if (sp.isNotEmpty) sp,
      if (yt.isNotEmpty) yt,
    ];

    final results = await Future.wait(
      urls.map((url) async {
        try {
          return await fetch(url);
        } catch (e) {
          return e;
        }
      }),
    );

    LatestRelease? best;
    Object? lastError;
    for (final result in results) {
      if (result is LatestRelease) {
        if (best == null || result.releaseDateMs >= best.releaseDateMs) {
          best = result;
        }
      } else {
        lastError = result;
      }
    }

    if (best != null) return best;
    throw lastError ?? StateError('Не удалось загрузить релиз');
  }

  void close() {
    _ym.close();
    _spotify.close();
    _youtubeMusic.close();
  }
}
