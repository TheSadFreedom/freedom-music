import 'package:flutter_test/flutter_test.dart';
import 'package:freedom_music/new_releases/models.dart';
import 'package:freedom_music/new_releases/watchlist_store.dart';

void main() {
  test('WatchedArtist round-trips linksUpdatedAtMs', () {
    final artist = WatchedArtist.linksOnly(
      name: 'NEXTTIME',
      yandexUrl: 'https://music.yandex.ru/artist/1',
      spotifyUrl: 'https://open.spotify.com/artist/2',
      youtubeMusicUrl: 'https://music.youtube.com/channel/UC',
      tracked: true,
      linksUpdatedAtMs: 42,
    );
    final again = WatchedArtist.fromJson(artist.toJson());
    expect(again.name, 'NEXTTIME');
    expect(again.yandexUrl, artist.yandexUrl);
    expect(again.spotifyUrl, artist.spotifyUrl);
    expect(again.youtubeMusicUrl, artist.youtubeMusicUrl);
    expect(again.tracked, isTrue);
    expect(again.linksUpdatedAtMs, 42);
  });

  test('WatchlistStore upsert replaces by normalized name', () {
    final a = WatchedArtist.linksOnly(
      name: 'Artist',
      yandexUrl: 'https://a',
      linksUpdatedAtMs: 1,
    );
    final b = a.copyWith(
      yandexUrl: 'https://b',
      linksUpdatedAtMs: 2,
    );
    final list = WatchlistStore.upsert([a], b);
    expect(list, hasLength(1));
    expect(list.first.yandexUrl, 'https://b');
    expect(list.first.linksUpdatedAtMs, 2);
  });
}
