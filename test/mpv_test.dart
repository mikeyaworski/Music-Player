@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/play_queue.dart';
import 'package:music_player/engine/mpv_engine.dart';
import 'package:music_player/player.dart';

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
