@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/playlists.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppModel app;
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
    final flutter = Platform.environment['FLUTTER_ROOT']!;
    final script = File('test/fixtures/fake_tools.dart').absolute.path;
    app.importer.startProcess =
        (
          tool,
          args, {
          workingDirectory,
          environment,
          includeParentEnvironment = true,
          runInShell = false,
          mode = ProcessStartMode.normal,
        }) => Process.start(
          '$flutter/bin/cache/dart-sdk/bin/dart.exe',
          [script, tool, ...args],
          workingDirectory: workingDirectory,
          environment: environment,
        );
  });
  tearDown(() {
    app.playlists.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> import() =>
      app.importFromYoutube(link, wholePlaylist: false, makePlaylist: true);
  List<String?>? made() => app.playlists
      .named('Favorites')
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
    expect(made(), null);

    await import();
    expect((app.importer.added, app.importer.alreadyHere), (2, 2));
    expect(made(), all);
  });
}
