import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/car.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/player.dart';

class _Engine extends AudioEngine {
  @override
  void open(Track track, {required bool play, int startMs = 0}) =>
      onEvent(PlayingChanged(play));
  @override
  void setNext(Track? track) {}
  @override
  void play() => onEvent(PlayingChanged(true));
  @override
  void pause() => onEvent(PlayingChanged(false));
  @override
  void stop() {}
  @override
  void seek(int ms) {}
  @override
  void setGain(double db) {}
}

class _Meter extends LoudnessMeter {
  @override
  Future<LoudnessReading?> measure(String file) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppModel app;
  late CarBrowser car;
  List<String> titles(List<CarItem> l) => [for (final i in l) i.title];
  CarItem item(List<CarItem> l, String title) =>
      l.firstWhere((i) => i.title == title);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('car');
    final root = dir.path.replaceAll('\\', '/');
    for (final n in ['One', 'Two', 'Three', '4']) {
      File('test/fixtures/untagged_cbr.mp3').copySync('$root/$n.mp3');
    }
    final library = Library('$root/.data')..open(root);
    await library.refresh();
    final store = PlaylistStore()..open(root);
    app = AppModel(
      library,
      store,
      PlayerController(_Engine(), library, '$root/.data'),
      Loudness(_Meter(), '$root/.data'),
      '$root/.data',
    );
    final two = library.find('Two.mp3')!, one = library.find('One.mp3')!;
    store.create('Mix', [two, one]);
    store.create('Leg day', [one], 'Gym');
    store.create('Old', [one]);
    store.archive(store.named('Old')!);
    car = CarBrowser(app);
  });
  tearDown(() {
    app.player.save();
    app.playlists.dispose();
    dir.deleteSync(recursive: true);
  });

  test('has the playlists in their folders, without the archive', () {
    expect(titles(car.children(CarBrowser.root)), ['Playlists', 'Songs']);
    final lists = car.children('playlists');
    expect(titles(lists), ['Gym', 'Mix']);
    expect(lists.last.subtitle, '2 songs');
    expect(titles(car.children(lists.first.id)), ['Leg day']);
    expect(titles(car.children(lists.last.id)), ['Shuffle all', 'Two', 'One']);
  });

  test('goes on with the list that a song was chosen from', () {
    car.pick(item(car.children('playlist/Mix'), 'Two').id);
    expect(app.player.current!.path, 'Two.mp3');
    expect(app.player.playing, isTrue);
    app.player.next();
    expect(app.player.current!.path, 'One.mp3');
    car.pick(item(car.children('songs'), 'Shuffle all').id);
    expect(app.player.queue.shuffle, isTrue);
    expect(app.player.queue.upNextCount, 3);
  });

  test('splits a long list by letter', () {
    final long = CarBrowser(app, longest: 3);
    final letters = long.children('songs');
    expect(titles(letters), ['Shuffle all', '#', 'O', 'T']);
    final t = long.children(letters.last.id);
    expect(titles(t), ['Shuffle all', 'Three', 'Two']);
    long.pick(t.last.id);
    expect(app.player.current!.path, 'Two.mp3');
  });

  test('searches, also by voice', () {
    expect(titles(car.search('t')), ['Three', 'Two']);
    expect(titles(car.search('mix')), ['Mix']);
    expect(car.search(' '), isEmpty);
    car.pick('search/mix');
    expect(app.player.current!.path, 'Two.mp3');
    car.pick('search/three');
    expect(app.player.current!.path, 'Three.mp3');
    app.player.pause();
    car.pick('search/');
    expect(app.player.playing, isTrue);
    car.pick('songs\ngone.mp3'); // Deleted meanwhile.
    expect(app.player.current!.path, 'Three.mp3');
  });
}
