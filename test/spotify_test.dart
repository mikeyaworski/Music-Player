import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/song.dart';
import 'package:music_player/core/spotify.dart';
import 'package:music_player/core/spotify_account.dart';
import 'package:music_player/core/youtube_search.dart';

const _id = '37i9dQZF1DXcBWIGoYBM5M';

String _page(int songs, {String by = 'someone', String kind = 'track'}) =>
    '<html><script id="__NEXT_DATA__" type="application/json">${jsonEncode({
      'props': {
        'pageProps': {
          'state': {
            'data': {
              'entity': {
                'name': 'Mix',
                'subtitle': by,
                'trackList': [
                  for (var i = 0; i < songs; i++) {'uri': 'spotify:track:$i', 'title': 'Song $i', 'subtitle': 'Tyler, The Creator,\u00a0Björk', 'duration': 1000, 'entityType': kind},
                ],
              },
            },
          },
        },
      },
    })}</script></html>';

Future<String> _problem(Future<Object?> work) async {
  try {
    await work;
  } on ImportProblem catch (e) {
    return e.message;
  }
  return '';
}

void main() {
  test('understands Spotify links', () {
    for (final link in [
      'https://open.spotify.com/playlist/$_id?si=abc',
      'https://open.spotify.com/intl-de/playlist/$_id',
      'https://open.spotify.com/user/me/playlist/$_id/',
      'spotify:playlist:$_id',
    ]) {
      final got = ImportLink(link);
      expect(
        (got.spotify, got.video, got.playlist),
        (_id, null, null),
        reason: link,
      );
    }
    for (final link in [
      'https://open.spotify.com/track/$_id?si=abc&utm_source=copy-link',
      'https://open.spotify.com/intl-de/track/$_id',
      'spotify:track:$_id',
    ]) {
      final got = ImportLink(link);
      expect((got.spotifyTrack, got.spotify), (_id, null), reason: link);
    }
    for (final bad in [
      'https://open.spotify.com/album/$_id',
      'https://open.spotify.com/track/short',
      'https://open.spotify.com/playlist/short',
      'https://evil.com/playlist/$_id',
      'https://evilopen.spotify.com.evil.com/playlist/$_id',
      'https://spotify.link/abc',
    ]) {
      expect(() => ImportLink(bad), throwsA(isA<ImportProblem>()), reason: bad);
    }
  });

  test('reads a single song', () async {
    Future<SpotifyTrack> load(String? page) => SpotifyTrack.load(
      _id,
      fetch: (url) async {
        expect('$url', 'https://open.spotify.com/embed/track/$_id');
        return page;
      },
    );
    String page(Map<String, Object?> entity) =>
        '<script id="__NEXT_DATA__" type="application/json">${jsonEncode({
          'props': {
            'pageProps': {
              'state': {
                'data': {'entity': entity},
              },
            },
          },
        })}</script>';
    final track = await load(
      page({
        'type': 'track',
        'name': 'Patek',
        'artists': [
          {'name': 'Future'},
          {'name': 'Lil Uzi Vert'},
        ],
        'duration': 280665,
      }),
    );
    expect(track.name, 'Future, Lil Uzi Vert - Patek');
    expect((track.uri, track.durationMs), ('spotify:track:$_id', 280665));
    for (final bad in [
      null,
      '<html>',
      page({'type': 'episode', 'name': 'Talk', 'artists': []}),
    ]) {
      expect(await _problem(load(bad)), contains('that song'));
    }
  });

  group('without an account', () {
    Future<SpotifyPlaylist> load(String? page, int? count) =>
        SpotifyPlaylist.load(
          _id,
          fetch: (url) async => url.path.startsWith('/embed')
              ? page
              : '<meta name="music:song_count" content="$count"/>',
        );
    test('reads what anybody can see', () async {
      final list = await load(_page(3), 3);
      expect((list.name, list.tracks.length, list.notice), ('Mix', 3, null));
      expect(list.tracks.first.artists, ['Tyler, The Creator', 'Björk']);
      expect(list.tracks.first.name, 'Tyler, The Creator, Björk - Song 0');
      expect((await load(_page(100), 100)).notice, null);
    });
    test('never leaves songs out without saying so', () async {
      expect(await _problem(load(_page(100), 150)), contains('has 150 songs'));
      expect(await _problem(load(_page(100), null)), contains('more than 100'));
      // Not even an account helps with these.
      final own = await load(_page(100, by: 'Spotify'), 150);
      expect(own.tracks, hasLength(100));
      expect(own.notice, contains('150'));
      expect((await load(_page(98), 99)).notice, contains('has 99'));
    });
    test('explains what went wrong', () async {
      expect(await _problem(load(null, 0)), contains('private'));
      expect(await _problem(load('<html>', 0)), contains('private'));
      expect(await _problem(load(_page(0), 0)), contains('No songs'));
      expect(
        await _problem(load(_page(2, kind: 'episode'), 2)),
        contains('No songs'),
      );
    });
  });

  group('with an account', () {
    late Directory dir;
    late SpotifyAccount account;
    late List<(Uri, String?, Map<String, String>?)> asked;
    late SpotifyAnswer Function(Uri, Map<String, String>?) answer;
    SpotifyAnswer ok(Object? j) =>
        (status: 200, body: jsonEncode(j), retryAfter: null);
    SpotifyAnswer tokens(String n) =>
        ok({'access_token': 'a$n', 'refresh_token': 'r$n', 'expires_in': 3600});
    SpotifyAccount open() => SpotifyAccount(dir.path)
      ..wait = ((_) async {})
      ..send = (url, {token, form}) async {
        asked.add((url, token, form));
        return answer(url, form);
      };
    const client = '0123456789abcdef0123456789abcdef';
    setUp(() {
      dir = Directory.systemTemp.createTempSync('spotify');
      asked = [];
      account = open();
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    Future<int> visit(Uri url) async {
      final http = HttpClient();
      try {
        final r = await (await http.getUrl(url)).close();
        await r.drain<void>();
        return r.statusCode;
      } finally {
        http.close(force: true);
      }
    }

    var refused = 0;
    final ports = <int>{};
    Future<void> connect() => account.connect(client, (page) async {
      final q = page.queryParameters;
      final back = Uri.parse(q['redirect_uri']!);
      ports.add(back.port);
      // The app only listens once the browser is open.
      unawaited(() async {
        // Something else that knows the address, but not the secret.
        refused = await visit(
          back.replace(queryParameters: {'code': 'x', 'state': 'x'}),
        );
        await visit(
          back.replace(queryParameters: {'code': 'good', 'state': q['state']!}),
        );
      }());
    });

    test('connects, and remembers it', () async {
      String? challenge;
      answer = (url, form) {
        expect(url.toString(), 'https://accounts.spotify.com/api/token');
        expect((form!['code'], form['client_id']), ('good', client));
        challenge = form['code_verifier'];
        return tokens('1');
      };
      await connect();
      expect(refused, 404);
      expect(challenge, hasLength(greaterThan(42)));
      expect(sha256.convert(utf8.encode(challenge!)).bytes, hasLength(32));
      expect(account.connected, isTrue);
      account = open();
      expect((account.connected, account.clientId), (true, client));

      // Later on it only takes a new token.
      answer = (url, form) => form != null
          ? tokens('2')
          : url.path.endsWith('/items')
          ? ok({
              'total': 250,
              'items':
                  [
                        for (var i = 0; i < 100; i++)
                          {
                            'item': {
                              'type': 'track',
                              'uri': 'u${url.queryParameters['offset']}-$i',
                              'name': 'Song $i',
                              'duration_ms': 5000,
                              'artists': [
                                {'name': 'A'},
                              ],
                            },
                          },
                      ]
                      .take(url.queryParameters['offset'] == '200' ? 50 : 100)
                      .toList(),
            })
          : ok({'name': 'Long'});
      asked.clear();
      final list = (await account.load(_id))!;
      expect((list.name, list.tracks.length), ('Long', 250));
      expect(list.tracks.last.uri, 'u200-49');
      expect(asked.first.$3!['refresh_token'], 'r1');
      expect(asked.last.$2, 'a2');
      expect(asked, hasLength(5));
      expect(open().connected, isTrue);

      account.disconnect();
      expect((open().connected, open().clientId), (false, client));
    });

    test('says when the permission is gone', () async {
      answer = (_, _) => tokens('1');
      await connect();
      account = open();
      answer = (_, _) =>
          (status: 400, body: '{"error":"invalid_grant"}', retryAfter: null);
      expect(await _problem(account.load(_id)), contains('Connect again'));
      expect(account.connected, isFalse);
    });

    test('waits when asked to, and skips what isn\'t a song', () async {
      answer = (_, _) => tokens('1');
      await connect();
      var busy = 2;
      answer = (url, _) {
        if (busy-- > 0) return (status: 429, body: '{}', retryAfter: 1);
        return url.path.endsWith('/items')
            ? ok({
                'total': 3,
                'items': [
                  {'item': null},
                  {
                    'item': {'type': 'episode', 'name': 'Talk', 'uri': 'e'},
                  },
                  {
                    'track': {'type': 'track', 'name': 'Old', 'artists': []},
                  },
                ],
              })
            : ok({'name': 'N'});
      };
      expect((await account.load(_id))!.tracks.single.title, 'Old');
      answer = (_, _) => (
        status: 429,
        body: '{"error":{"reason":"QUOTA_EXCEEDED"}}',
        retryAfter: 1,
      );
      asked.clear();
      expect(await _problem(account.load(_id)), contains('Try again later'));
      expect(asked, hasLength(1));
      answer = (_, _) => (status: 404, body: '', retryAfter: null);
      expect(await account.load(_id), isNull);
    });

    test('uses a port that is free', () async {
      ports.clear();
      answer = (_, _) => tokens('1');
      await connect();
      final taken = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        ports.single,
      );
      await connect();
      await taken.close();
      expect(ports, hasLength(2));
    });

    test('can be cancelled', () async {
      expect(await _problem(account.connect('x', (_) async {})), isNotEmpty);
      expect(
        await account.connect(client, (_) async => account.cancel()),
        isFalse,
      );
      expect((account.connecting, account.connected), (false, false));
    });
  });

  test('tells whether songs are the same', () {
    for (final (artists, title, artist, name, same) in [
      (
        ['Queen'],
        'Bohemian Rhapsody - Remastered 2011',
        'Queen',
        'Bohemian Rhapsody',
        true,
      ), //
      (['Prince'], '1999 - 2019 Remaster', 'Prince', '1999', true),
      (['Prince'], '1999', 'Prince', '1999 (Remastered)', true),
      (['Prince'], '1999 - Remastered', 'Prince', '1999', true),
      (['S'], 'Rock - 2015 - Remaster', 'S', 'Rock', true),
      (['Björk'], 'Jóga', 'bjork', 'joga', true),
      (
        ['Eminem', 'Rihanna'],
        'Monster (feat. Rihanna)',
        'Eminem',
        'The Monster',
        true,
      ),
      (['A', 'B'], 'Song feat. B - Live', 'A', 'Song (Live)', true),
      (
        ['Van Morrison'],
        'Brown Eyed Girl',
        '',
        'Van Morrison - Brown Eyed Girl (Official Video)',
        true,
      ),
      (
        ['The Weeknd'],
        'Blinding Lights',
        'TheWeekndVEVO',
        'The Weeknd - Blinding Lights (Official Audio)',
        true,
      ),
      (['!!!'], 'Heart of Hearts', '!!!', 'Heart of Hearts', true),
      (['宇多田ヒカル'], '初恋', '宇多田ヒカル', '初恋', true),
      (['Eric Prydz'], 'Opus - Radio Edit', 'Eric Prydz', 'Opus', true),
      // Another version, song or artist.
      (
        ['Queen'],
        'Bohemian Rhapsody',
        'Queen',
        'Bohemian Rhapsody (Live)',
        false,
      ),
      (['A'], 'Song - X Remix', 'A', 'Song', false),
      (['New Order'], 'Blue Monday', 'New Order', 'Blue', false),
      (['Adele'], 'Hello', 'Lionel Richie', 'Hello', false),
      (['Adele'], 'Hello', '', 'Hello', false),
      (['A'], 'Song (With You)', 'A', 'Song', false),
      (['!!!'], 'Me', '???', 'Me', false),
    ]) {
      final track = SpotifyTrack('u', title, artists);
      expect(
        TrackMatcher([Song(path: 'p', title: name, artist: artist)])
            .find(track)
            ?.path,
        same ? 'p' : null,
        reason: '$title / $artist $name',
      );
    }
  });

  test('picks the result that fits', () {
    const track = SpotifyTrack('u', 'Song', ['A'], durationMs: 200000);
    YoutubeResult r(String id, String title, int seconds, {String by = 'A'}) =>
        YoutubeResult(id, title, by: by, durationMs: seconds * 1000);
    String? best(List<YoutubeResult> all) => TrackMatcher.best(track, all)?.id;
    expect(
      best([
        r('1', 'Song (Live)', 200),
        r('2', 'Song', 220),
        r('3', 'Song', 201),
        r('4', 'Song', 200),
      ]),
      '3',
    );
    expect(best([r('1', 'Song', 200, by: 'B'), r('2', 'Song', 220)]), '2');
    expect(best([r('1', 'Song', 3600)]), null); // An hour of it.
    expect(best([r('1', 'Song', 0)]), '1');
    expect(best([]), null);
  });
}
