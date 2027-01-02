import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'importer.dart';
import 'later.dart';
import 'song.dart';
import 'youtube_search.dart';

/// A song on Spotify. It can't be downloaded from there, but this is
/// enough to find it elsewhere.
class SpotifyTrack {
  final String uri, title;
  final List<String> artists;

  /// 0 if unknown.
  final int durationMs;
  const SpotifyTrack(this.uri, this.title, this.artists, {this.durationMs = 0});

  String get name => artists.isEmpty ? title : '${artists.join(', ')} - $title';

  /// What to type into a search. More artists than one tend to bring up less.
  String get searchText => [?artists.firstOrNull, title].join(' ');

  /// Reads the song from the page that other sites embed, which anybody can see.
  ///
  /// [fetch] gives null for a page that doesn't exist. Throws an [ImportProblem]
  /// if it doesn't work out.
  static Future<SpotifyTrack> load(
    String id, {
    required Future<String?> Function(Uri) fetch,
  }) async {
    final page = await fetch(Uri.https('open.spotify.com', '/embed/track/$id'));
    if (_entity(page ?? '')
        case {
              'type': 'track',
              'name': final String title,
              'artists': final List artists,
            } &&
            final Map entity
        when title.trim().isNotEmpty) {
      return SpotifyTrack('spotify:track:$id', title.trim(), [
        for (final a in artists)
          if (a case {'name': final String name} when name.trim().isNotEmpty)
            name.trim(),
      ], durationMs: (entity['duration'] as num? ?? 0).round());
    }
    throw const ImportProblem('Spotify doesn\'t show that song.');
  }
}

/// What an embedded page is about. Null if it doesn't say.
Object? _entity(String page) {
  final data = RegExp(
    r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
  ).firstMatch(page)?.group(1);
  try {
    if (jsonDecode(data ?? '') case {
      'props': {
        'pageProps': {'state': {'data': {'entity': final Object entity}}},
      },
    }) {
      return entity;
    }
  } on FormatException {
    // Not a page like that.
  }
  return null;
}

/// Spotify only shows this, or all of it, to somebody with an account.
class NeedsSpotifyAccount extends ImportProblem {
  const NeedsSpotifyAccount(super.message);
}

/// The songs of a Spotify playlist, in order.
class SpotifyPlaylist {
  /// Without an account, Spotify shows no more songs than this.
  static const limit = 100;

  final String name;
  final List<SpotifyTrack> tracks;

  /// Why some songs may be missing. Null if they are all there.
  final String? notice;
  const SpotifyPlaylist(this.name, this.tracks, {this.notice});

  /// Reads the playlist with the user's account if there is one, or else from
  /// the page that other sites embed, which anybody can see.
  ///
  /// [fetch] gives null for a page that doesn't exist, and [ask] for a playlist
  /// that the account can't read. Throws an [ImportProblem] if it doesn't work
  /// out, also if an account is needed to get all songs.
  static Future<SpotifyPlaylist> load(
    String id, {
    required Future<String?> Function(Uri) fetch,
    Future<SpotifyPlaylist?> Function(String id)? ask,
  }) async {
    final all = await ask?.call(id);
    if (all != null) return _notEmpty(all);
    final page = await fetch(
      Uri.https('open.spotify.com', '/embed/playlist/$id'),
    );
    final found = page == null ? null : parse(page);
    if (found == null) {
      if (ask == null) {
        throw const NeedsSpotifyAccount(
          'Spotify doesn\'t show that playlist to everybody. If it is private, '
          'make it public, choose a CSV file of it, or connect Spotify.',
        );
      }
      throw const ImportProblem(
        'Spotify doesn\'t show that playlist. Those that it made just for you '
        'can\'t be imported.',
      );
    }
    final (:list, :shown, :bySpotify) = found;
    _notEmpty(list);
    // The usual page has few of the songs, but says how many there are.
    String? full;
    try {
      full = await fetch(Uri.https('open.spotify.com', '/playlist/$id'));
    } on ImportProblem {
      // Then it isn't known.
    }
    final count = RegExp(r'"music:song_count" content="(\d+)"')
        .firstMatch(full ?? '');
    final total = int.tryParse(count?.group(1) ?? '');
    if (total == null ? shown < limit : total <= shown) return list;
    if (shown >= limit && ask == null && !bySpotify) {
      throw NeedsSpotifyAccount(
        '"${list.name}" has ${total ?? 'maybe more than $limit'} songs, but '
        'without an account Spotify only shows $shown. Save it as '
        'CSV with Exportify or TuneMyMusic and choose that file, or connect '
        'Spotify.',
      );
    }
    return SpotifyPlaylist(
      list.name,
      list.tracks,
      notice:
          'Spotify only shows $shown songs of "${list.name}", which has '
          '${total ?? 'maybe more'}. To get the others, copy them to a playlist '
          'of your own, save that as CSV and import the file.',
    );
  }

  static SpotifyPlaylist _notEmpty(SpotifyPlaylist list) => list.tracks.isEmpty
      ? throw const ImportProblem('No songs were found in that playlist.')
      : list;

  /// Null if there is no playlist on the page. What it has can include podcasts,
  /// which only count as [shown].
  static ({SpotifyPlaylist list, int shown, bool bySpotify})? parse(
    String page,
  ) {
    if (_entity(page)
        case {'name': final String name, 'trackList': final List list} &&
            final Map entity) {
      final tracks = [
        for (final t in list)
          if (t
              case {
                'entityType': 'track', // Rather than a podcast.
                'uri': final String uri,
                'title': final String title,
              }
              when title.trim().isNotEmpty)
            SpotifyTrack(
              uri,
              title.trim(),
              // Names may have commas too, but with an ordinary space.
              '${t['subtitle'] ?? ''}'
                  .split(',\u00a0')
                  .map((a) => a.trim())
                  .where((a) => a.isNotEmpty)
                  .toList(),
              durationMs: (t['duration'] as num? ?? 0).round(),
            ),
      ];
      return (
        list: SpotifyPlaylist(name.trim(), tracks),
        shown: list.length,
        bySpotify: entity['subtitle'] == 'Spotify',
      );
    }
    return null;
  }

  /// Gets a page as text.
  static Future<String?> fetchPage(Uri url) async {
    final r = await askSpotify((client) async {
      return (await client.getUrl(url)).close();
    });
    if (r.status == 404) return null;
    if (r.status == 200) return r.body;
    throw ImportProblem('Spotify answered with ${r.status}.');
  }
}

/// Sends one request, and explains it if there is no answer.
Future<({int status, String body, int? retryAfter})> askSpotify(
  Future<HttpClientResponse> Function(HttpClient) send,
) async {
  const patience = Duration(seconds: 30);
  final client = HttpClient()
    ..userAgent = 'music-player'
    ..connectionTimeout = patience;
  try {
    final r = await send(client).timeout(patience);
    return (
      status: r.statusCode,
      body: await utf8.decodeStream(r).timeout(patience),
      retryAfter: int.tryParse(r.headers.value('retry-after') ?? ''),
    );
  } on IOException {
    throw const ImportProblem('Couldn\'t reach Spotify.');
  } on TimeoutException {
    throw const ImportProblem('Couldn\'t reach Spotify.');
  } finally {
    client.close(force: true);
  }
}

/// Tells whether songs from different places are the same one. A live version
/// or a remix isn't, but a remaster is.
///
/// This is stricter than [SongFinder], since nobody looks at what it finds.
class TrackMatcher {
  final Map<String, List<Song>> _byTitle = {};

  TrackMatcher(Iterable<Song> songs) {
    for (final s in songs) {
      for (final (:artist, :title) in _readings(s.artist, s.title)) {
        if (artist.isNotEmpty) (_byTitle[_titleKey(title)] ??= []).add(s);
      }
    }
  }

  /// The song in the library that is this one.
  Song? find(SpotifyTrack track) {
    for (final s in _byTitle[_titleKey(track.title)] ?? const <Song>[]) {
      if (isSame(track, s.artist, s.title)) return s;
    }
    return null;
  }

  static bool isSame(SpotifyTrack track, String artist, String title) {
    final wanted = _titleKey(track.title);
    return _readings(artist, title).any((r) {
      if (_titleKey(r.title) != wanted) return false;
      final by = _words(r.artist);
      return track.artists.any(
        (a) =>
            by.containsAll(_words(a)) ||
            // It can be several artists, if that's all that is known.
            a.split(RegExp(r',\s|;')).any((one) => by.containsAll(_words(one))),
      );
    });
  }

  /// The best of the [results] of a search. Null if none is the song.
  static YoutubeResult? best(SpotifyTrack track, List<YoutubeResult> results) {
    const near = 5000, far = 30000;
    int off(YoutubeResult r) => r.durationMs == 0 || track.durationMs == 0
        ? far
        : (r.durationMs - track.durationMs).abs();
    final same = results.where((r) => isSame(track, r.by, r.title)).toList();
    // YouTube puts the most likely one first, so that decides among equals.
    return same.where((r) => off(r) <= near).firstOrNull ??
        same.where((r) => off(r) <= far).firstOrNull;
  }

  /// Videos and files without tags often have both names in the title.
  static List<({String artist, String title})> _readings(
    String artist,
    String title,
  ) {
    title = VideoTags.cleanTitle(title);
    final split = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(title);
    return [
      (artist: artist, title: title),
      if (split != null) (artist: split[1]!, title: split[2]!),
    ];
  }

  static final _guests = [
    RegExp(
      r'[(\[]\s*(?:feat|ft|featuring)\b[^()\[\]]*[)\]]',
      caseSensitive: false,
    ),
    // "(with X)" is a guest, but "(With You)" is part of the title.
    RegExp(r'[(\[]with\s[^()\[\]]*[)\]]'),
    RegExp(
      r'\s(?:feat\.?|ft\.?|featuring)\s.*?(?=\s+[(\[]|\s+[-–—]\s|$)',
      caseSensitive: false,
    ),
  ];

  /// Notes on a version that is still the same recording.
  static final _edition = RegExp(
    r'\b(?:(?<=\s[-–]\s)\d{4}\s+[-–]\s+remaster(?:ed)?|'
    r'(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?'
    r'(?:\s+(?:version|\d{4}))*|'
    r'radio\s+edit|(?:single|album|original|mono|stereo)\s+(?:version|mix))\b',
    caseSensitive: false,
  );

  static String _titleKey(String title) {
    var t = title;
    for (final g in _guests) {
      t = t.replaceAll(g, ' ');
    }
    t = t.replaceAll(_edition, ' ');
    return (_words(t.trim().isEmpty ? title : t).toList()..sort()).join(' ');
  }

  /// Never empty, as there are artists called "!!!".
  static Set<String> _words(String s) {
    final words = SongFinder.words(s);
    return words.isEmpty ? {fold(s).trim()} : words;
  }
}
