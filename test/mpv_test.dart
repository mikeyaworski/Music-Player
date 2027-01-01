@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/play_queue.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/tags.dart';
import 'package:music_player/engine/mpv_engine.dart';
import 'package:music_player/engine/mpv_loudness.dart';
import 'package:music_player/player.dart';

import 'wav.dart';

/// Runs the player against the real libmpv, without sound. Needs a Windows
/// build first, which is what downloads libmpv.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dll = File('windows/libmpv/0.42.0/libmpv-2.dll').absolute;

  group('player', () {
    late Directory dir;
    late Library library;
    late MpvEngine engine;
    late PlayerController player;
    late List<String> messages;

    Future<void> until(bool Function() done, String what) async {
      final limit = DateTime.now().add(const Duration(seconds: 8));
      while (!done()) {
        if (DateTime.now().isAfter(limit)) fail('Timed out waiting: $what');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    bool on(String path) =>
        player.queue.current == path && player.position.value > 0;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('mpv');
      final music = Directory('${dir.path}/music ä #1 & 100%')..createSync();
      for (final (from, to) in [
        ('v24.mp3', 'a.mp3'), ('a.flac', 'b.flac'), ('a.opus', 'ü 日本.opus'), //
        ('a.m4a', 'd.m4a'),
      ]) {
        File('test/fixtures/$from').copySync('${music.path}/$to');
      }
      File('${music.path}/c-broken.mp3').writeAsStringSync('not audio' * 500);
      library = Library(dir.path)..open(music.path.replaceAll('\\', '/'));
      await library.refresh();
      engine = MpvEngine(dll.path, silent: true);
      player = PlayerController(engine, library, dir.path);
      messages = [];
      player.onMessage = messages.add;
    });
    tearDown(() async {
      player.save(); // Cancels the pending save.
      engine.dispose();
      dir.deleteSync(recursive: true);
    });

    test('shows the song of another device in its place', () async {
      const channel = MethodChannel('music_player/windows');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final titles = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'nowPlaying') {
          titles.add((call.arguments as Map)['title']);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> press(String button) => messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('button', button)),
        (_) {},
      );
      final pressed = <String>[];
      engine.onElsewhere = (what, _) => pressed.add(what);

      final song = {
        'title': 'Far away',
        'artist': 'Someone · Phone',
        'album': '',
        'playing': true,
        'positionMs': 0,
      };
      engine.showElsewhere(song);
      engine.showElsewhere({...song, 'positionMs': 5000}); // Nothing new.
      await press('toggle');
      await press('next');
      expect(titles, ['Far away']);
      expect(pressed, ['toggle', 'next']);

      engine.showElsewhere(null);
      await press('next');
      expect(titles, ['Far away', '']);
      expect(pressed.length, 2);
    });

    test('hides the song from Windows, but not that there is one', () async {
      const channel = MethodChannel('music_player/windows');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final shown = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'nowPlaying') shown.add(call.arguments as Map);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      player.songHidden = true;
      expect(shown.last['title'], '');
      player.playFrom(library.songs, 0);
      await until(() => player.playing && on('a.mp3'), 'first song');
      for (final s in shown.skip(1)) {
        expect([s['title'], s['artist'], s['album']], ['Music Player', '', '']);
      }
      player.songHidden = false;
      expect(shown.last['title'], player.current!.title);
    });

    test('plays through a list, skipping what can\'t be played', () async {
      player.playFrom(library.songs, 0);
      await until(() => player.playing && on('a.mp3'), 'first song');
      await until(() => on('b.flac'), 'second song');
      await until(() => on('d.m4a'), 'the song after the broken one');
      expect(messages, ['Couldn\'t play c-broken']);
      await until(() => on('ü 日本.opus'), 'last song');
      await until(() => !player.playing, 'the end');
      player.play();
      await until(() => player.playing && on('ü 日本.opus'), 'playing again');
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('goes on while the tags of its songs are edited', () async {
      final music = library.root!;
      Future<void> edit(String name) async {
        writeTags(File('$music/$name'), {'title': 'New $name, a longer title'});
        await library.refresh();
        player.retagged(name);
      }

      File('$music/c-broken.mp3').deleteSync();
      await library.refresh();
      player.playFrom(library.songs, 0);
      await until(() => player.playing && on('a.mp3'), 'first song');
      final at = player.position.value;
      await edit('a.mp3'); // Playing now.
      await edit('b.flac'); // Loaded to come next.
      expect(player.current!.title, 'New a.mp3, a longer title');
      expect(player.position.value, greaterThanOrEqualTo(at));
      player.seek(1000);
      await until(() => player.position.value >= 1000, 'seeking');
      await until(() => on('b.flac'), 'second song');
      await until(() => on('d.m4a'), 'third song');
      await edit('d.m4a');
      player.seek(500);
      await until(() => on('ü 日本.opus'), 'last song');
      expect(messages, isEmpty);
      final names = Directory(music).listSync().map((f) => f.path);
      expect(names.where((n) => n.contains('.syncthing')), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('leaves out the silence at both ends', () async {
      final music = library.root!;
      for (final f in Directory(music).listSync()) {
        f.deleteSync();
      }
      for (final name in ['1.wav', '2.wav']) {
        writeWav(File('$music/$name'), [(3.0, 0.0), (2.5, 0.3), (2.0, 0.0)]);
      }
      await library.refresh(force: true);
      final meter = MpvLoudnessMeter(dll.path);
      addTearDown(meter.dispose);
      final loudness = Loudness(meter, dir.path)..absolute = library.absolute;
      final trimmed = PlayerController(
        engine,
        library,
        dir.path,
        loudness: loudness,
      );
      player.save();
      player = trimmed; // For on() and tearDown.
      loudness.spare = () => library.songs;
      await loudness.poke();
      expect(loudness.partOf(library.songs.first).from, closeTo(2900, 30));
      expect(loudness.partOf(library.songs.first).to, closeTo(5800, 30));

      final watch = Stopwatch()..start();
      final seen = <int>[], lengths = <int>{};
      trimmed.position.addListener(() => seen.add(trimmed.position.value));
      trimmed.addListener(() => lengths.add(trimmed.durationMs));
      trimmed.playFrom(library.songs, 0);
      await until(() => on('1.wav'), 'start');
      await until(() => on('2.wav'), 'the second song');
      expect(watch.elapsedMilliseconds, inInclusiveRange(2500, 4500));
      expect(seen.every((ms) => ms >= 0 && ms <= 2950), isTrue);
      expect(lengths, everyElement(closeTo(2900, 60)));

      trimmed.seek(1000);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(trimmed.position.value, closeTo(1100, 200));

      // Switched off, the same moment of the song is 2.9 seconds further on.
      trimmed.pause();
      await until(() => !trimmed.playing, 'pause');
      final at = trimmed.position.value;
      loudness.skipSilence = false;
      trimmed.silenceChanged();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(trimmed.position.value, closeTo(at + 2900, 60));
      expect(trimmed.durationMs, closeTo(7500, 30));
      expect(trimmed.playing, isFalse);
    });

    test('pause, seek, skip and queue', () async {
      player.playFrom(library.songs, 0);
      await until(() => on('a.mp3'), 'start');
      player.pause();
      await until(() => !player.playing, 'pause');
      player.seek(1500);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(player.position.value, closeTo(1500, 60));
      player.addToQueue([library.find('d.m4a')!]);
      player.play();
      await until(() => on('d.m4a'), 'queued song');
      player.previous();
      await until(() => on('a.mp3'), 'previous');
      player.next();
      await until(() => on('b.flac'), 'next');
    });

    test('repeat one loops', () async {
      player.queue.repeat = LoopMode.one;
      player.playFrom(library.songs, 0);
      await until(() => on('a.mp3'), 'start');
      player.seek(1700);
      await until(() => player.position.value < 1000, 'second time round');
      expect(player.queue.current, 'a.mp3');
      await until(() => player.position.value > 300, 'still playing');
    });

    test('resumes a saved session, paused', () async {
      player.playFrom(library.songs, 1);
      await until(() => on('b.flac'), 'start');
      player.pause();
      player.seek(1000);
      player.save();
      final second = MpvEngine(dll.path, silent: true);
      final again = PlayerController(second, library, dir.path)..restore();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(again.current!.path, 'b.flac');
      expect(again.position.value, closeTo(1000, 60));
      expect(again.playing, isFalse);
      again.play();
      await until(() => again.position.value > 1300, 'resume');
      again.save();
      second.dispose();
    });
  }, skip: dll.existsSync() ? false : 'Run "flutter build windows" first');
}
