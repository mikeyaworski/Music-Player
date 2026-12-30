import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/controls.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/nearby.dart';
import 'package:music_player/core/remote_secret.dart';
import 'package:music_player/core/secure_link.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/lock_screen.dart';
import 'package:music_player/player.dart';
import 'package:music_player/remote.dart';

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
  void stop() => onEvent(PlayingChanged(false));
  @override
  void seek(int ms) {}
  @override
  void setGain(double db) {}
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const secret = 'a secret for this test';
  late Directory dir;
  late PlayerController player;
  late Controls controls;
  late Remote remote;
  late ServerSocket mac;
  late NearbyDevice device;
  SecureLink? link;

  /// What the lock screen was told, and what the Mac was.
  final shown = <Map<Object?, Object?>?>[];
  final asked = <Object?>[];

  Map<String, dynamic> state({bool playing = true, int at = 5000}) => {
    'state': {
      'song': {
        'path': 'x.mp3',
        'title': 'X',
        'artist': 'Someone',
        'album': 'Y',
      },
      'playing': playing,
      'positionMs': at,
      'durationMs': 200000,
      'shuffle': false,
      'repeat': 'off',
      'volume': 50,
    },
  };

  Future<void> until(bool Function() done) async {
    final watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed.inSeconds > 8) fail('It took too long: $shown $asked');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> press(String what, [Object? value]) =>
      messenger.handlePlatformMessage(
        LockScreen.channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(what, value)),
        (_) {},
      );

  setUp(() async {
    shown.clear();
    asked.clear();
    messenger.setMockMethodCallHandler(LockScreen.channel, (call) async {
      shown.add(call.arguments as Map<Object?, Object?>?);
      return null;
    });
    dir = Directory.systemTemp.createTempSync('lock');
    final root = dir.path.replaceAll('\\', '/');
    File('test/fixtures/untagged_cbr.mp3').copySync('$root/Here.mp3');
    final library = Library('$root/.data')..open(root);
    await library.refresh();
    player = PlayerController(_Engine(), library, '$root/.data');
    controls = Controls(player, library);
    final free = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final port = free.port;
    free.close();
    remote =
        Remote(
            controls,
            secret: RemoteSecret()
              ..open(root)
              ..set(secret),
            volume: null,
            setVolume: (_) {},
            toggleMute: () {},
            listenPort: port,
            sendTo: const [],
          )
          ..id = 'phone'
          ..name = 'Phone'
          ..setOn(true);
    LockScreen(controls, remote).attach();
    mac = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    mac.listen((s) {
      link = SecureLink(
        s,
        Uint8List.fromList(utf8.encode(secret)),
        server: true,
        onMessage: (m) => m['do'] == null
            ? link!.send({
                'queue': {'queued': <String>[], 'upNext': <String>[]},
                ...state(),
              })
            : asked.add([m['do'], ...m['args'] as List]),
        onClosed: () {},
      );
    });
    device = NearbyDevice('mac', 'Mac', mac.address, mac.port, DateTime.now());
    remote.choose(device);
    await until(() => remote.connected && shown.isNotEmpty);
  });

  tearDown(() async {
    remote.dispose();
    remote.secret.dispose();
    link?.close();
    await mac.close();
    player.save();
    dir.deleteSync(recursive: true);
  });

  test('shows what the other device plays, and which that is', () async {
    expect(shown, [
      {
        'id': 'x.mp3',
        'title': 'X',
        'artist': 'Someone · Mac',
        'album': 'Y',
        'playing': true,
        'positionMs': 5000,
        'durationMs': 200000,
        'volume': 50.0,
      },
    ]);
    // It counts on by itself, unless someone seeks on the other device.
    link!.send({'positionMs': 5300});
    link!.send({'positionMs': 90000});
    await until(() => shown.length > 1);
    expect(shown.last!['positionMs'], 90000);
    expect(shown.length, 2);
    remote.choose(null);
    expect(shown.last, isNull);
  });

  test('passes on what is pressed', () async {
    await press('pause');
    await press('next');
    await press('seek', 1000);
    await press('volume', 55.0);
    await until(() => asked.length == 4);
    expect(asked, [
      ['pause'],
      ['next'],
      ['seek', 1000],
      ['volume', 55],
    ]);
    link!.send(state(playing: false));
    await until(() => shown.last!['playing'] == false);
  });

  test('puts it right if a button had no effect', () async {
    final before = shown.length;
    await press('pause'); // The Mac here goes on playing.
    await until(() => shown.length > before);
    expect(shown.last!['playing'], isTrue);
  });

  test('a press connects again if the connection was lost', () async {
    link!.close();
    await until(() => !remote.connected);
    await press('pause');
    expect(asked, isEmpty);
    await until(() => asked.isNotEmpty);
    expect(asked, [
      ['pause'],
    ]);
  });

  test('music on the phone itself goes first', () async {
    player.playFrom(player.library.songs, 0);
    expect(shown.last, isNull);
    player.pause();
    expect(shown.last!['title'], 'X');
  });
}
