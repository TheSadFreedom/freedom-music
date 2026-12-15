import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'network_util.dart';

/// Fetches latest album/single from YouTube Music via InnerTube WEB_REMIX.
class YoutubeMusicClient {
  YoutubeMusicClient({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) '
      'Gecko/20100101 Firefox/128.0';

  static const _apiKey = 'AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDNX30';
  static const _browseUrl =
      'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false&key=$_apiKey';

  /// Channel / browse id: UC… or other YTM browse ids.
  static final _channelIdRe = RegExp(
    r'(?:https?://)?(?:music\.)?youtube\.com/(?:channel|browse)/([A-Za-z0-9_-]+)',
    caseSensitive: false,
  );

  static final _handleRe = RegExp(
    r'(?:https?://)?(?:music\.)?youtube\.com/@([A-Za-z0-9._-]+)',
    caseSensitive: false,
  );

  static final _channelIdBareRe = RegExp(r'^(UC[A-Za-z0-9_-]{20,})$');

  static final _externalIdJsonRe = RegExp(
    r'"externalId"\s*:\s*"(UC[A-Za-z0-9_-]{20,})"',
  );

  static final _metaIdentifierRe = RegExp(
    r'<meta\s+itemprop="identifier"\s+content="(UC[A-Za-z0-9_-]{20,})"',
    caseSensitive: false,
  );

  static final _canonicalChannelRe = RegExp(
    r'rel="canonical"\s+href="[^"]*?/channel/(UC[A-Za-z0-9_-]{20,})"',
    caseSensitive: false,
  );

  static final _browseIdUcInHtmlRe = RegExp(
    r'"browseId"\s*:\s*"(UC[A-Za-z0-9_-]{20,})"',
  );

  static final _channelIdInHtmlRe = RegExp(
    r'"channelId"\s*:\s*"(UC[A-Za-z0-9_-]{20,})"',
  );

  /// Immediate UC… / browse id when present in the URL.
  static String? parseArtistId(String input) {
    final raw = input.trim();
    if (raw.isEmpty) return null;
    final fromUrl = _channelIdRe.firstMatch(raw)?.group(1);
    if (fromUrl != null) return fromUrl;
    if (_channelIdBareRe.hasMatch(raw)) return raw;
    return null;
  }

  static String? parseHandle(String input) {
    return _handleRe.firstMatch(input.trim())?.group(1);
  }

  /// True for /channel/UC…, /browse/…, bare UC…, or /@handle.
  static bool isYoutubeMusicUrl(String input) {
    return parseArtistId(input) != null || parseHandle(input) != null;
  }

  static String artistUrl(String artistId) =>
      'https://music.youtube.com/channel/$artistId';

  static String releaseUrl(String browseId) =>
      'https://music.youtube.com/browse/$browseId';

  Future<LatestRelease> fetchLatestRelease(String rawUrl) async {
    var artistId = parseArtistId(rawUrl);
    if (artistId == null) {
      final handle = parseHandle(rawUrl);
      if (handle == null) {
        throw StateError(
          'Нужна ссылка music.youtube.com/channel/UC… или music.youtube.com/@…',
        );
      }
      artistId = await resolveHandle(handle);
    }

    final root = await _browse({'browseId': artistId});
    final artistName = _artistName(root) ?? 'Артист';
    final candidates = <_YtmRelease>[];
    _collectReleases(root, candidates);

    // Shelves only if the artist page itself had no albums/singles.
    if (candidates.isEmpty) {
      final shelves = [
        for (final shelf in _albumShelves(root))
          if (shelf.params != null) shelf,
      ];
      if (shelves.isNotEmpty) {
        final pages = await Future.wait(
          shelves.map((shelf) async {
            try {
              return await _browse({
                'browseId': shelf.browseId,
                'params': shelf.params,
              });
            } catch (_) {
              return null;
            }
          }),
        );
        for (final page in pages) {
          if (page != null) _collectReleases(page, candidates);
        }
      }
    }

    if (candidates.isEmpty) {
      throw StateError('На странице YouTube Music нет альбомов или синглов');
    }

    candidates.sort((a, b) {
      final byMs = b.releaseDateMs.compareTo(a.releaseDateMs);
      if (byMs != 0) return byMs;
      return b.year.compareTo(a.year);
    });
    final best = candidates.first;

    return LatestRelease(
      source: ReleaseSource.youtubeMusic,
      artistId: artistId,
      artistName: artistName,
      artistUrl: artistUrl(artistId),
      title: best.title,
      typeLabel: best.typeLabel,
      dateLabel: best.dateLabel,
      releaseDateMs: best.releaseDateMs,
      coverUrl: best.coverUrl,
      releaseUrl: releaseUrl(best.browseId),
    );
  }

  static final Map<String, String> _handleCache = {};

  /// Resolves `@handle` to a UC… channel id via the public channel page.
  ///
  /// `music.youtube.com/@…` often has no channel id in the HTML shell,
  /// so we resolve through `youtube.com/@…` first.
  Future<String> resolveHandle(String handle) async {
    final clean = handle.trim().replaceFirst(RegExp(r'^@'), '');
    if (clean.isEmpty) {
      throw StateError('Пустой @handle YouTube Music');
    }
    final cacheKey = clean.toLowerCase();
    final cached = _handleCache[cacheKey];
    if (cached != null) return cached;

    final candidates = <String>[
      'https://www.youtube.com/@$clean',
      'https://music.youtube.com/@$clean',
    ];

    Object? lastError;
    for (final url in candidates) {
      try {
        final html = await _getHtml(url);
        final id = _channelIdFromHtml(html);
        if (id != null) {
          _handleCache[cacheKey] = id;
          return id;
        }
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ??
        StateError('Не удалось найти канал для @$clean');
  }

  String? _channelIdFromHtml(String html) {
    // Prefer stable identity fields over the first random channelId on the page.
    final fromExternal = _externalIdJsonRe.firstMatch(html)?.group(1);
    if (fromExternal != null) return fromExternal;
    final fromMeta = _metaIdentifierRe.firstMatch(html)?.group(1);
    if (fromMeta != null) return fromMeta;
    final fromCanonical = _canonicalChannelRe.firstMatch(html)?.group(1);
    if (fromCanonical != null) return fromCanonical;
    final fromBrowse = _browseIdUcInHtmlRe.firstMatch(html)?.group(1);
    if (fromBrowse != null) return fromBrowse;
    final fromChannel = _channelIdInHtmlRe.firstMatch(html)?.group(1);
    if (fromChannel != null) return fromChannel;
    // Fallback: first UC… that looks like a channel id.
    return RegExp(r'(UC[A-Za-z0-9_-]{22,})').firstMatch(html)?.group(1);
  }

  Future<String> _getHtml(String url) async {
    return withNetworkRetry(() async {
      final response = await _http.get(
        Uri.parse(url),
        headers: {
          'User-Agent': _ua,
          'Accept': 'text/html,application/xhtml+xml',
          'Accept-Language': 'ru-RU,ru;q=0.9,en;q=0.8',
        },
      );
      if (response.statusCode == 404) {
        throw StateError('Канал не найден');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Страница недоступна (${response.statusCode})');
      }
      return utf8.decode(response.bodyBytes, allowMalformed: true);
    });
  }

  Future<Map<String, dynamic>> _browse(Map<String, dynamic> body) async {
    return withNetworkRetry(() async {
      final payload = <String, dynamic>{
        'context': {
          'client': {
            'clientName': 'WEB_REMIX',
            'clientVersion': '1.20240724.00.00',
            'hl': 'ru',
            'gl': 'RU',
          },
        },
        ...body,
      };
      final response = await _http.post(
        Uri.parse(_browseUrl),
        headers: {
          'User-Agent': _ua,
          'Content-Type': 'application/json',
          'Accept': '*/*',
          'Origin': 'https://music.youtube.com',
          'Referer': 'https://music.youtube.com/',
          'X-Goog-Visitor-Id': 'visitor',
        },
        body: jsonEncode(payload),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          'YouTube Music недоступен (${response.statusCode})',
        );
      }
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map) {
        throw StateError('Некорректный ответ YouTube Music');
      }
      return Map<String, dynamic>.from(decoded);
    });
  }

  String? _artistName(Map<String, dynamic> root) {
    final header = root['header'];
    if (header is Map) {
      final musicImmersive = header['musicImmersiveHeaderRenderer'];
      if (musicImmersive is Map) {
        final title = _runsText(musicImmersive['title']);
        if (title != null && title.isNotEmpty) return title;
      }
      final visual = header['musicVisualHeaderRenderer'];
      if (visual is Map) {
        final title = _runsText(visual['title']);
        if (title != null && title.isNotEmpty) return title;
      }
    }
    return null;
  }

  List<_ShelfNav> _albumShelves(Map<String, dynamic> root) {
    final out = <_ShelfNav>[];
    void walk(Object? node) {
      if (node is Map) {
        final carousel = node['musicCarouselShelfRenderer'];
        if (carousel is Map) {
          final header = carousel['header'];
          final headerRenderer = header is Map
              ? header['musicCarouselShelfBasicHeaderRenderer']
              : null;
          if (headerRenderer is Map) {
            final title = (_runsText(headerRenderer['title']) ?? '')
                .toLowerCase();
            final endpoint = headerRenderer['moreContentButton'];
            final button = endpoint is Map ? endpoint['buttonRenderer'] : null;
            final nav = button is Map ? button['navigationEndpoint'] : null;
            final browse = nav is Map ? nav['browseEndpoint'] : null;
            if (browse is Map) {
              final browseId = '${browse['browseId'] ?? ''}'.trim();
              final params = '${browse['params'] ?? ''}'.trim();
              final looksAlbum =
                  title.contains('альбом') ||
                  title.contains('сингл') ||
                  title.contains('album') ||
                  title.contains('single') ||
                  title.contains('ep') ||
                  title.contains('релиз') ||
                  title.contains('release');
              if (browseId.isNotEmpty && looksAlbum) {
                out.add(
                  _ShelfNav(
                    browseId: browseId,
                    params: params.isEmpty ? null : params,
                  ),
                );
              }
            }
          }
        }
        for (final value in node.values) {
          walk(value);
        }
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    walk(root);
    return out;
  }

  void _collectReleases(Object? node, List<_YtmRelease> out) {
    if (node is Map) {
      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map) {
        final release = _fromTwoRow(twoRow);
        if (release != null) out.add(release);
      }
      for (final value in node.values) {
        _collectReleases(value, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectReleases(item, out);
      }
    }
  }

  _YtmRelease? _fromTwoRow(Map data) {
    final titleNav = data['title'];
    final title = _runsText(titleNav);
    if (title == null || title.isEmpty) return null;

    final browseId = _browseIdFrom(titleNav) ?? _browseIdFrom(data);
    if (browseId == null || browseId.isEmpty) return null;

    // Albums / singles / EPs use MPREb_… browse ids.
    final pageType = _pageType(data);
    final isAlbumPage =
        pageType == 'MUSIC_PAGE_TYPE_ALBUM' ||
        pageType == 'MUSIC_PAGE_TYPE_AUDIOBOOK' ||
        browseId.startsWith('MPREb_');
    if (!isAlbumPage) return null;

    final subtitleRuns = _subtitleRuns(data);
    var typeRaw = '';
    var year = 0;
    for (final run in subtitleRuns) {
      final text = run.trim();
      if (text.isEmpty || text == '•') continue;
      if (RegExp(r'^\d{4}$').hasMatch(text)) {
        year = int.tryParse(text) ?? 0;
      } else if (typeRaw.isEmpty) {
        typeRaw = text;
      }
    }

    final typeLabel = _typeLabel(typeRaw);
    final coverUrl = _thumbnailUrl(data);
    final releaseDateMs = year > 0
        ? DateTime.utc(year, 1, 1).millisecondsSinceEpoch
        : 0;
    final dateLabel = year > 0 ? '$year' : 'Дата неизвестна';

    return _YtmRelease(
      browseId: browseId,
      title: title,
      typeLabel: typeLabel,
      year: year,
      releaseDateMs: releaseDateMs,
      dateLabel: dateLabel,
      coverUrl: coverUrl,
    );
  }

  String _typeLabel(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.contains('single') || t.contains('сингл')) return 'Сингл';
    if (t.contains('ep') || t.contains('мини')) return 'EP';
    if (t.contains('album') || t.contains('альбом')) return 'Альбом';
    if (t.isEmpty) return 'Релиз';
    return raw.trim();
  }

  String? _runsText(Object? node) {
    if (node is! Map) return null;
    if (node['simpleText'] is String) {
      final t = (node['simpleText'] as String).trim();
      return t.isEmpty ? null : t;
    }
    final runs = node['runs'];
    if (runs is! List) return null;
    final buf = StringBuffer();
    for (final run in runs) {
      if (run is Map && run['text'] != null) buf.write(run['text']);
    }
    final t = buf.toString().trim();
    return t.isEmpty ? null : t;
  }

  List<String> _subtitleRuns(Map data) {
    final subtitle = data['subtitle'];
    if (subtitle is! Map) return const [];
    final runs = subtitle['runs'];
    if (runs is! List) return const [];
    return [
      for (final run in runs)
        if (run is Map) '${run['text'] ?? ''}',
    ];
  }

  String? _browseIdFrom(Object? node) {
    if (node is! Map) return null;
    final endpoint = node['navigationEndpoint'] ?? node;
    if (endpoint is! Map) return null;
    final browse = endpoint['browseEndpoint'];
    if (browse is Map) {
      final id = '${browse['browseId'] ?? ''}'.trim();
      if (id.isNotEmpty) return id;
    }
    final runs = node['runs'];
    if (runs is List) {
      for (final run in runs) {
        final id = _browseIdFrom(run);
        if (id != null) return id;
      }
    }
    return null;
  }

  String? _pageType(Map data) {
    final endpoint = data['navigationEndpoint'];
    if (endpoint is! Map) return null;
    final browse = endpoint['browseEndpoint'];
    if (browse is! Map) return null;
    final ctx = browse['browseEndpointContextSupportedConfigs'];
    if (ctx is! Map) return null;
    final music = ctx['browseEndpointContextMusicConfig'];
    if (music is! Map) return null;
    return '${music['pageType'] ?? ''}'.trim();
  }

  String _thumbnailUrl(Map data) {
    final thumb = data['thumbnailRenderer'] ?? data['thumbnail'];
    List? sources;
    if (thumb is Map) {
      final musicThumb = thumb['musicThumbnailRenderer'];
      if (musicThumb is Map) {
        final nested = musicThumb['thumbnail'];
        if (nested is Map) sources = nested['thumbnails'] as List?;
      }
      sources ??= thumb['thumbnails'] as List?;
    }
    if (sources == null || sources.isEmpty) return '';
    String best = '';
    var bestW = -1;
    for (final item in sources) {
      if (item is! Map) continue;
      final url = '${item['url'] ?? ''}'.trim();
      final w = item['width'] is num ? (item['width'] as num).toInt() : 0;
      if (url.isEmpty) continue;
      if (w >= bestW) {
        bestW = w;
        best = url;
      }
    }
    return best;
  }

  void close() => _http.close();
}

class _YtmRelease {
  const _YtmRelease({
    required this.browseId,
    required this.title,
    required this.typeLabel,
    required this.year,
    required this.releaseDateMs,
    required this.dateLabel,
    required this.coverUrl,
  });

  final String browseId;
  final String title;
  final String typeLabel;
  final int year;
  final int releaseDateMs;
  final String dateLabel;
  final String coverUrl;
}

class _ShelfNav {
  const _ShelfNav({required this.browseId, this.params});

  final String browseId;
  final String? params;
}
