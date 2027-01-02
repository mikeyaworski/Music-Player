import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/spotify.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/player.dart';

class _NoEngine extends Fake implements AudioEngine {
  @override
  void Function(EngineEvent) onEvent = (_) {};
  @override
  void setNext(Track? track) {}
}

class _NoMeter extends LoudnessMeter {
  @override
  Future<LoudnessReading?> measure(String file) async => null;
}

/// Videos that can't be downloaded.
var _failing = const <String>{};

/// What was searched for.
final _searches = <String>[];

/// Stands in for a program that has already finished. Nothing is started.
class _Done extends Fake implements Process {
  final String out, err;
  _Done(this.out, this.err);
  @override
  int get pid => 0;
  @override
  Stream<List<int>> get stdout => Stream.value(utf8.encode(out));
  @override
  Stream<List<int>> get stderr => Stream.value(utf8.encode(err));
  @override
  Future<int> get exitCode async => err.isEmpty ? 0 : 1;
}

/// Plays yt-dlp and ffmpeg: a playlist of four videos, one of them twice.
Future<Process> _fakeTool(
  String tool,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
  bool runInShell = false,
  ProcessStartMode mode = ProcessStartMode.normal,
}) async {
  if (args.last.endsWith('version')) return _Done('fake', '');
  if (tool == 'ffmpeg') {
    File(args[args.indexOf('-i') + 1]).copySync(args.last);
    return _Done('', '');
  }
  if (args.contains('--dump-single-json')) {
    if (args.last.contains('search')) {
      _searches.add(args.last);
      final n = RegExp(r'Tune(?: |%20|\+)(\d)').firstMatch(args.last)![1]!;
      // YouTube Music doesn't have number 4, and nobody has number 5.
      final entries = [
        if (n != '5' && (n != '4' || args.last.startsWith('ytsearch')))
          {'id': 'video00000$n', 'title': 'Tune $n', 'channel': 'Band'},
      ];
      return _Done(jsonEncode({'entries': entries}), '');
    }
    if (args.last.endsWith('PLgone')) {
      return _Done('', 'ERROR: No such playlist');
    }
    if (args.last.endsWith('PLother')) {
      final entries = [
        for (final n in [5, 1]) {'id': 'video00000$n', 'title': 'Song $n'},
      ];
      return _Done(jsonEncode({'title': 'Other', 'entries': entries}), '');
    }
    final entries = [
      for (final n in [4, 2, 1, 2, 3])
        {
          'id': 'video00000$n',
          'title': n == 3
              ? '[Private video]'
              : 'Artist - Song $n (Lyric Video)',
        },
    ];
    return _Done(jsonEncode({'title': 'Favorites', 'entries': entries}), '');
  }
  final id = args.last.split('=').last;
  if (_failing.contains(id)) return _Done('', 'ERROR: Not available');
  File('test/fixtures/a.m4a').copySync('$workingDirectory/$id.m4a');
  File('$workingDirectory/$id.info.json')
      .writeAsStringSync(jsonEncode({'id': id, 'title': 'Song $id'}));
  return _Done('', '');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppModel app;
  var kills = 0;
  const link = 'https://www.youtube.com/playlist?list=PLabc';
  const all = ['video000004', 'video000002', 'video000001', 'video000003'];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('import');
    final root = dir.path.replaceAll('\\', '/');
    final library = Library('$root/.data')..open(root);
    app = AppModel(
      library,
      PlaylistStore()..open(root),
      PlayerController(_NoEngine(), library, '$root/.data'),
      Loudness(_NoMeter(), '$root/.data')..enabled = false,
      '$root/.data',
    );
    app.importer
      ..startProcess = _fakeTool
      ..killProcess = (_) => kills++;
    kills = 0;
    _failing = const {};
  });
  tearDown(() {
    app.playlists.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> import([String links = link]) =>
      app.importFromYoutube(links, wholePlaylist: false, makePlaylist: true);
  List<String?>? made([String name = 'Favorites']) => app.playlists
      .named(name)
      ?.entries
      .map((e) => youtubeIdOf(e.path))
      .toList();

  test('songs that were skipped still go into the playlist', () async {
    await import();
    expect(app.importer.problem, null);
    expect((app.importer.added, app.importer.repeats), (4, 1));
    expect(made(), all);

    app.playlists.delete(app.playlists.named('Favorites')!);
    await import(); // Everything is here already.
    expect((app.importer.added, app.importer.alreadyHere), (0, 4));
    expect(app.imported, hasLength(4));
    expect(made(), all);

    // Again with the playlist there: nothing is doubled.
    app.playlists.removeAt(app.playlists.named('Favorites')!, {3});
    await import();
    expect(made(), all);
  });

  test('stopping and importing again gives the whole playlist', () async {
    void stopAfterTwo() {
      if (app.importer.done == 2) app.importer.cancel();
    }

    app.importer.addListener(stopAfterTwo);
    await import();
    app.importer.removeListener(stopAfterTwo);
    expect(app.importer.added, 2);
    expect(kills, lessThan(2));
    expect(made(), null);

    await import();
    expect((app.importer.added, app.importer.alreadyHere), (2, 2));
    expect(made(), all);
  });

  test('names the songs that failed, for the download-later list', () async {
    _failing = {'video000002', 'video000003'};
    await import();
    expect(app.importer.failures.map((f) => f.reason).toSet(), {
      'Not available',
    });
    expect(app.importer.failures, hasLength(2));
    expect(app.importer.failedSongs, ['Artist - Song 2']); // 3 is private.
    expect(made(), ['video000004', 'video000001']);
    expect(app.imported, hasLength(2));
  });

  test('takes several playlists and videos at once', () async {
    const other = 'https://www.youtube.com/playlist?list=PLother';
    const gone = 'https://www.youtube.com/playlist?list=PLgone';
    await import('$link\n$gone  https://youtu.be/video000006,$other\n');
    // Six different videos; one is in both playlists, one twice in the first.
    expect((app.importer.added, app.importer.repeats), (6, 2));
    expect(made(), all);
    expect(made('Other'), ['video000005', 'video000001']);
    expect(app.playlists.playlists, hasLength(2));
    expect(app.importer.problem, contains('PLgone: No such playlist'));

    // In the order of the links, for adding them to a playlist by hand.
    expect(app.imported.map((s) => youtubeIdOf(s.path)), [
      ...all, 'video000006', 'video000005', //
    ]);

    // One wrong link stops it before anything is downloaded.
    await import('$other https://example.com/x');
    expect(app.importer.problem, startsWith('https://example.com/x: '));
    expect(app.importer.log, isEmpty);
  });

  test('stopping keeps the playlists that were finished', () async {
    void stop() {
      if (app.importer.done == 5) app.importer.cancel();
    }

    app.importer.addListener(stop);
    await import(
      '$link https://www.youtube.com/playlist?list=PLother '
      'https://youtu.be/video000006',
    );
    app.importer.removeListener(stop);
    expect(app.importer.added, 5);
    expect(made(), all);
  });

  group('from Spotify', () {
    const spotify = 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M';
    setUp(() {
      _searches.clear();
      app.importer.fetchPage = (url) async => url.path.startsWith('/embed')
          ? '<script id="__NEXT_DATA__">${jsonEncode({
              'props': {
                'pageProps': {
                  'state': {
                    'data': {
                      'entity': {
                        'name': 'Mix',
                        'trackList': [
                          for (final n in [2, 9, 4, 5, 2, 1]) {'uri': 'u$n', 'title': 'Tune $n', 'subtitle': 'Band', 'entityType': 'track'},
                        ],
                      },
                    },
                  },
                },
              },
            })}</script>'
          : null;
      // Number 9 is here already, though not from YouTube.
      File('test/fixtures/a.m4a').copySync('${dir.path}/own.m4a');
    });

    test('finds and imports what isn\'t here yet', () async {
      await app.library.refresh();
      final own = app.library.songs.single;
      expect(
        await app.editTags(own, {'title': 'Tune 9', 'artist': 'Band'}),
        null,
      );
      await import(spotify);
      expect(app.importer.problem, null);
      expect(
        (app.importer.added, app.importer.alreadyHere, app.importer.repeats),
        (3, 1, 1),
      );
      expect(_searches.where((s) => s.contains('9')), isEmpty);
      // Two for number 4, and two in vain for 5.
      expect(_searches, hasLength(6));
      expect(app.importer.failedSongs, ['Band - Tune 5']);
      final paths = app.playlists.named('Mix')!.entries.map((e) => e.path);
      expect(paths.map((p) => youtubeIdOf(p) ?? p), [
        'video000002', 'own.m4a', 'video000004', 'video000001', //
      ]);
      expect(app.imported, hasLength(4));
      expect(app.importer.done, app.importer.total);
    });

    group('a single song', () {
      const song = 'https://open.spotify.com/track/3f9RZbFJrmttvXYwiwqDlb?si=x';
      void tune(int n) =>
          app.importer.fetchPage = (url) async =>
              '<script id="__NEXT_DATA__">${jsonEncode({
                'props': {
                  'pageProps': {
                    'state': {
                      'data': {
                        'entity': {
                          'type': 'track', 'name': 'Tune $n', //
                          'artists': [
                            {'name': 'Band'},
                          ],
                        },
                      },
                    },
                  },
                },
              })}</script>';

      test('is found and imported, without a playlist', () async {
        tune(2);
        await import(song);
        expect(app.importer.problem, null);
        expect(app.importer.failures, isEmpty);
        expect(app.importer.added, 1);
        expect(app.imported.map((s) => youtubeIdOf(s.path)), ['video000002']);
        expect(app.playlists.all, isEmpty);
        await import(song);
        expect((app.importer.added, app.importer.alreadyHere), (0, 1));
      });

      test('can be kept for later if there is no match', () async {
        tune(5);
        await import(song);
        expect(app.importer.problem, null);
        expect(app.importer.failedSongs, ['Band - Tune 5']);
      });

      test('doesn\'t stop other links if it is gone', () async {
        app.importer.fetchPage = (_) async => null;
        await import(song);
        expect(app.importer.problem, contains('that song'));
        await import('$song https://youtu.be/video000001');
        expect(app.importer.problem, startsWith('Song 3f9RZb'));
        expect(app.importer.added, 1);
      });
    });

    test('imports playlists from files too, with links or without', () async {
      Future<void> files(String links) => app.importFromYoutube(
        links,
        wholePlaylist: false,
        makePlaylist: true,
        files: [
          for (final (name, tunes) in [
            ('File', [2, 1]),
            ('Second', [1, 5]),
          ])
            SpotifyPlaylist(name, [
              for (final n in tunes) SpotifyTrack('u$n', 'Tune $n', ['Band']),
            ]),
        ],
      );
      await files('');
      expect(app.importer.problem, null);
      expect((app.importer.added, app.importer.repeats), (2, 1));
      expect(made('File'), ['video000002', 'video000001']);
      expect(made('Second'), ['video000001']);
      expect(app.importer.failedSongs, ['Band - Tune 5']);

      await files('$link https://www.youtube.com/playlist?list=PLgone');
      expect(app.importer.problem, contains('PLgone'));
      expect(made(), all);
      // Two videos, each by the link and by the file.
      expect(app.importer.alreadyHere, 4);
    });

    test('doesn\'t download a video that is here under another name', () async {
      await import('https://youtu.be/video000002');
      await import(spotify);
      expect(
        app.importer.failures.map((f) => f.title),
        contains('Band - Tune 5'),
      );
      expect(app.importer.alreadyHere, 1);
      expect(
        dir.listSync().where((f) => f.path.contains('video000002')),
        hasLength(1),
      );
    });
  });
}
