import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/song.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/player.dart';

import 'fake_youtube.dart';

class _Engine extends Fake implements AudioEngine {
  Track? open_;
  @override
  void Function(EngineEvent) onEvent = (_) {};
  @override
  void open(Track track, {required bool play, int startMs = 0}) {
    open_ = track;
    onEvent(PlayingChanged(play));
  }

  @override
  void setNext(Track? track) {}
  @override
  void stop() => open_ = null;
}

class _NoMeter extends LoudnessMeter {
  @override
  Future<LoudnessReading?> measure(String file) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppModel app;
  late _Engine engine;
  const added = 'New result00001 [result00001].m4a';

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('replace');
    for (final n in ['One', 'Two', 'Three']) {
      File('test/fixtures/untagged_cbr.mp3').copySync('${dir.path}/$n.mp3');
    }
    final root = dir.path.replaceAll('\\', '/');
    final library = Library('$root/.data')..open(root);
    await library.refresh();
    app = AppModel(
      library,
      PlaylistStore()..open(root),
      PlayerController(engine = _Engine(), library, '$root/.data'),
      Loudness(_NoMeter(), '$root/.data')..enabled = false,
      '$root/.data',
    );
    app.importer.startProcess = fakeYoutube;
    Song s(String n) => library.find('$n.mp3')!;
    app.playlists.create('A', [s('One'), s('Two'), s('Three')]);
    app.playlists.create('B', [s('One')]);
  });
  tearDown(() {
    app.player.save();
    app.playlists.dispose();
    dir.deleteSync(recursive: true);
  });

  Song song(String path) => app.library.find(path)!;
  bool exists(String path) => File('${dir.path}/$path').existsSync();
  List<String> entries(String name) => [
    for (final e in app.playlists.named(name)!.entries) e.path,
  ];

  test('keeping the new song puts it in the place of the original', () async {
    app.player.playFrom([song('One.mp3'), song('Two.mp3')], 0);
    app.player.addToQueue([song('Two.mp3')]);
    expect(await app.importReplacement(song('Two.mp3'), 'result00001'), isTrue);
    // Nothing is lost before the user has decided.
    expect(exists('Two.mp3') && exists(added), isTrue);
    expect(entries('A'), ['One.mp3', 'Two.mp3', 'Three.mp3']);
    // Added by hand while deciding: it shouldn't be there twice.
    app.playlists.add(app.playlists.named('A')!, [song(added)]);

    await app.keepReplacement();
    expect((exists('Two.mp3'), exists(added)), (false, true));
    expect(entries('A'), ['One.mp3', added, 'Three.mp3']);
    expect(entries('B'), ['One.mp3']);
    expect(app.player.queue.queued, [added]);
    expect(app.player.queue.upNextAt(0), added);
    expect(app.player.current!.path, 'One.mp3');
    expect(app.library.find('Two.mp3'), null);
    expect(app.replacing.value, null);
  });

  test('goes over to the new song if the original is playing', () async {
    app.player.playFrom([song('One.mp3'), song('Two.mp3')], 1);
    await app.importReplacement(song('Two.mp3'), 'result00001');
    await app.keepReplacement();
    expect(app.player.current!.path, added);
    expect(engine.open_!.id, added);
  });

  test('discarding the new song leaves everything as it was', () async {
    app.player.playFrom([song('One.mp3'), song('Three.mp3')], 0);
    await app.importReplacement(song('Two.mp3'), 'result00001');
    app.player.playNow(song(added));
    expect(engine.open_!.id, added);
    app.playlists.add(app.playlists.named('B')!, [song(added)]);

    await app.discardReplacement();
    expect((exists('Two.mp3'), exists(added)), (true, false));
    expect(entries('A'), ['One.mp3', 'Two.mp3', 'Three.mp3']);
    expect(entries('B'), ['One.mp3']);
    // The music goes on with what was to come.
    expect(app.player.current!.path, 'Three.mp3');
    expect(engine.open_!.id, 'Three.mp3');
    expect(app.replacing.value, null);
  });

  test('stops if there is nothing else to play', () async {
    await app.importReplacement(song('Two.mp3'), 'result00001');
    app.player.playNow(song(added));
    await app.discardReplacement();
    expect(app.player.hasSong, isFalse);
    expect(engine.open_, null);
  });

  test('never offers to discard a song that was there before', () async {
    await app.importVideo('result00001');
    expect(
      await app.importReplacement(song('Two.mp3'), 'result00001'),
      isFalse,
    );
    expect(app.replacing.value, null);
  });

  test('a failed import replaces nothing', () async {
    expect(
      await app.importReplacement(song('Two.mp3'), 'result00003'),
      isFalse,
    );
    expect(app.importer.problem, 'Not available');
    expect(app.replacing.value, null);
    expect(exists('Two.mp3'), isTrue);
  });
}
