import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/controls.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/nearby.dart';
import 'package:music_player/core/play_queue.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/remote_secret.dart';
import 'package:music_player/core/secure_link.dart';
import 'package:music_player/core/song.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/player.dart';
import 'package:music_player/remote.dart';

class _Engine extends AudioEngine {
  String? song;
  int? soughtTo;
  @override
  void open(Track track, {required bool play, int startMs = 0}) {
    song = track.id;
    onEvent(PlayingChanged(play));
  }

  @override
  void setNext(Track? track) {}
  @override
  void play() => onEvent(PlayingChanged(true));
  @override
  void pause() => onEvent(PlayingChanged(false));
  @override
  void stop() {
    song = null;
    onEvent(PlayingChanged(false));
  }

  @override
  void seek(int ms) => soughtTo = ms;
  @override
  void setGain(double db) {}
}

class _NoMeter implements LoudnessMeter {
  @override
  dynamic noSuchMethod(Invocation _) => null;
}

/// All that a device has for this.
class _Device {
  final Directory dir;
  final engine = _Engine();
  final volume = ValueNotifier<double>(100);
  final said = <String>[];
  late final Library library;
  late final PlayerController player;
  late final Controls controls;
  late final Remote remote;

  _Device._(this.dir);

  static Future<_Device> make(
    String name,
    List<String> songs, {
    required int port,
    required int otherPort,
    String? secret = 'the-same-secret-for-both--------',
  }) async {
    final d = _Device._(Directory.systemTemp.createTempSync('remote'));
    final root = d.dir.path.replaceAll('\\', '/');
    for (final s in songs) {
      File('test/fixtures/untagged_cbr.mp3').copySync('$root/$s.mp3');
    }
    d.library = Library('$root/.data')..open(root);
    await d.library.refresh();
    d.player = PlayerController(d.engine, d.library, '$root/.data')
      ..onMessage = (m) => d.said.add('here: $m');
    d.controls = Controls(d.player, d.library);
    d.remote =
        Remote(
            d.controls,
            secret: RemoteSecret()..open(root),
            volume: d.volume,
            setVolume: (v) => d.volume.value = v,
            toggleMute: () => d.volume.value = 0,
            listenPort: port,
            sendTo: [(InternetAddress.loopbackIPv4, otherPort)],
          )
          ..id = name
          ..name = name
          ..onMessage = d.said.add;
    if (secret != null) d.remote.secret.set(secret);
    d.remote.setOn(true);
    return d;
  }

  Song song(String name) => library.find('$name.mp3')!;

  Future<void> close() async {
    remote.dispose();
    remote.secret.dispose();
    player.save();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    dir.deleteSync(recursive: true);
  }
}

Future<void> until(bool Function() done, [String what = '']) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(seconds: 12)) fail('Never: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<int> freePort() async {
  final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final port = s.port;
  s.close();
  return port;
}

Uint8List hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

void main() {
  group('control', () {
    late _Device phone, desktop;

    Future<void> start({
      List<String> onPhone = const ['A', 'B', 'C'],
      List<String> onDesktop = const ['A', 'B', 'C'],
      String? other,
    }) async {
      final p = await freePort(), d = await freePort();
      phone = await _Device.make('Phone', onPhone, port: p, otherPort: d);
      desktop = await _Device.make(
        'Desktop',
        onDesktop,
        port: d,
        otherPort: p,
        secret: other ?? 'the-same-secret-for-both--------',
      );
    }

    Future<void> connect() async {
      await until(() => phone.remote.devices.isNotEmpty, 'found');
      phone.remote.choose(phone.remote.devices.single);
      await until(() => phone.remote.connected, 'connected');
    }

    tearDown(() async {
      await phone.close();
      await desktop.close();
    });

    test('shows and controls what another device plays', () async {
      await start();
      desktop.player.playFrom(desktop.library.songs, 0);
      await connect();
      final c = phone.controls;
      expect(phone.remote.target!.name, 'Desktop');
      expect(c.current!.path, desktop.player.current!.path);
      expect(c.playing, isTrue);
      expect(c.queue.upNextCount, 2);

      c.next();
      await until(() => c.current!.path == desktop.library.songs[1].path);
      c.toggle();
      await until(() => !desktop.player.playing && !c.playing);
      c.seek(0);
      await until(() => desktop.engine.soughtTo == 0);
      c.setShuffle(true);
      await until(() => desktop.player.queue.shuffle && c.queue.shuffle);
      c.cycleRepeat();
      await until(() => c.queue.repeat == LoopMode.all);
      c.setVolumeElsewhere(30);
      await until(() => desktop.volume.value == 30);
      c.toggleMuteElsewhere();
      await until(() => desktop.volume.value == 0);

      // What happens over there shows here.
      desktop.engine.onEvent(PositionChanged(1234));
      await until(() => c.position.value == 1234);

      // None of it touched this device.
      expect(phone.engine.song, isNull);
      expect(phone.player.hasSong, isFalse);
      phone.remote.choose(null);
      expect(c.hasSong, isFalse);
      expect(desktop.player.hasSong, isTrue);
    });

    test('changes the queue there', () async {
      await start();
      await connect();
      final c = phone.controls, there = desktop.player.queue;
      c.playFrom([phone.song('A'), phone.song('B'), phone.song('C')], 1);
      await until(() => desktop.engine.song == 'B.mp3');
      await until(() => c.queue.upNextCount == 1);
      c.addToQueue([phone.song('A'), phone.song('B')]);
      await until(() => c.queue.queued.length == 2);
      expect(phone.said, ['Added 2 songs to queue']);
      expect(desktop.said, isEmpty);
      c.moveQueued(0, 1);
      await until(() => listEquals(c.queue.queued, ['B.mp3', 'A.mp3']));
      c.removeQueued(0);
      await until(() => listEquals(there.queued, ['A.mp3']));
      await until(() => c.queue.queued.length == 1);
      c.jumpToUpNext(0);
      await until(() => desktop.engine.song == 'C.mp3');
      final undo = c.clear();
      await until(() => !desktop.player.hasSong && !c.hasSong);
      undo();
      await until(() => c.current?.path == 'C.mp3');
    });

    test('a row that moved on meanwhile is left alone', () async {
      await start();
      await connect();
      phone.controls.playFrom([phone.song('A'), phone.song('B')], 0);
      await until(() => phone.controls.queue.upNextCount == 1);
      desktop.player.playFrom([desktop.song('B'), desktop.song('C')], 0);
      phone.controls.removeUpNext(0); // Still shows B, but C is there now.
      await until(() => phone.controls.current?.path == 'B.mp3');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(desktop.player.queue.upNextAt(0), 'C.mp3');
    });

    test('says which songs the other does not have', () async {
      await start(onDesktop: ['A', 'C', 'D']);
      await connect();
      final c = phone.controls;
      c.playNow(phone.song('B'));
      await until(() => phone.said.isNotEmpty);
      expect(phone.said.single, 'B isn\'t on Desktop');
      expect(desktop.engine.song, isNull);
      c.playFrom([phone.song('A'), phone.song('B'), phone.song('C')], 2);
      await until(() => desktop.engine.song == 'C.mp3');
      // And shows a song that isn't here.
      desktop.player.playNow(desktop.song('D'));
      await until(() => c.current?.path == 'D.mp3');
      expect(c.current!.title, 'D');
    });

    test('devices with other secrets never meet', () async {
      await start(other: 'another-secret-altogether-------');
      phone.remote.setVisible(true);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(phone.remote.devices, isEmpty);
      expect(desktop.remote.devices, isEmpty);
    });

    test('a stranger who keeps connecting blocks nobody', () async {
      await start();
      await until(() => phone.remote.devices.isNotEmpty, 'found');
      final target = phone.remote.devices.single;
      var on = true;
      Future<void> hold() async {
        while (on) {
          final s = await Socket.connect(
            target.address,
            target.port,
            sourceAddress: InternetAddress('127.0.0.2'),
          );
          s.done.ignore();
          s.add(Uint8List(32));
          await s.drain<void>().catchError((_) {});
          s.destroy();
        }
      }

      final holding = [for (var i = 0; i < 40; i++) hold()];
      await Future<void>.delayed(const Duration(milliseconds: 300));
      phone.remote.choose(target);
      final watch = Stopwatch()..start();
      await until(() => phone.remote.connected, 'connected');
      expect(watch.elapsedMilliseconds, lessThan(2000));
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(phone.remote.connected, isTrue);
      on = false;
      desktop.remote.setOn(false);
      await Future.wait([for (final h in holding) h.catchError((_) {})]);
    }, skip: Platform.isMacOS ? 'Has only one loopback address' : false);

    test('others can not fill the memory', () async {
      await start();
      await connect();
      final many = [
        for (var i = 0; i < Remote.mostQueued; i++) phone.song('ABC'[i % 3]),
      ];
      phone.controls.addToQueue(many);
      final there = desktop.player.queue;
      await until(() => there.queued.length == many.length, 'queued');
      phone.controls.addToQueue([phone.song('A')]);
      phone.controls.playNext([phone.song('A')]);
      await until(() => phone.said.length == 3, 'refused');
      expect(phone.said.skip(1), everyElement('The queue on Desktop is full'));
      expect(there.queued.length, many.length);
    });

    test('only songs of the library can be played', () async {
      await start();
      await connect();
      File('${desktop.dir.path}/private.txt').writeAsStringSync('x');
      final root = desktop.dir.path;
      for (final path in [
        '$root/private.txt',
        'private.txt',
        '../${root.split('/').last}/A.mp3',
        'http://192.168.1.2/a.mp3',
      ]) {
        phone.said.clear();
        final song = Song(path: path, title: '', size: 0, modifiedMs: 0);
        phone.controls.playNow(song);
        await until(() => phone.said.isNotEmpty);
        phone.controls.playFrom([song], 0);
        await until(() => phone.said.length == 2);
        phone.controls.addToQueue([song]);
        await until(() => phone.said.length == 3);
        expect(phone.said, everyElement(endsWith('isn\'t on Desktop')));
      }
      expect(desktop.engine.song, isNull);
      expect(desktop.player.queue.queued, isEmpty);
    });

    test('comes back by itself', () async {
      await start();
      desktop.player.playFrom([desktop.song('A')], 0);
      await connect();
      desktop.remote.setOn(false);
      await until(() => !phone.remote.connected, 'lost');
      expect(phone.remote.target!.name, 'Desktop');
      phone.controls.next();
      expect(phone.said, ['Not connected to Desktop']);
      desktop.remote.setOn(true); // On another port.
      await until(() => phone.remote.connected, 'back');
      expect(phone.controls.current!.path, 'A.mp3');
    });

    test('an idle phone that is closed does not answer', () async {
      await start();
      await until(() => desktop.remote.devices.isNotEmpty, 'found');
      await desktop.remote.refresh();
      expect(desktop.remote.devices.single.name, 'Phone');
      phone.remote.setVisible(false);
      await desktop.remote.refresh();
      expect(desktop.remote.devices, isEmpty);
      phone.remote.setVisible(true);
      await until(() => desktop.remote.devices.isNotEmpty, 'found again');
    });

    test('a closed phone that plays still answers', () async {
      await start();
      await until(() => desktop.remote.devices.isNotEmpty, 'found');
      phone.player.playNow(phone.song('A'));
      phone.remote.setVisible(false);
      await desktop.remote.refresh();
      expect(desktop.remote.devices.single.name, 'Phone');
    });

    test('works both ways at once', () async {
      await start();
      await connect();
      await until(() => desktop.remote.devices.isNotEmpty);
      desktop.remote.choose(desktop.remote.devices.single);
      await until(() => desktop.remote.connected);
      phone.controls.playNow(phone.song('A'));
      desktop.controls.playNow(desktop.song('B'));
      await until(() => desktop.engine.song == 'A.mp3');
      await until(() => phone.engine.song == 'B.mp3');
    });

    test('connects to a device that has a long queue already', () async {
      await start();
      desktop.player.playFrom([
        for (var i = 0; i < 1388; i++) desktop.song('ABC'[i % 3]),
      ], 0);
      await connect();
      expect(phone.controls.current!.path, 'A.mp3');
      expect(phone.controls.queue.upNextCount, 500);
    });

    test('sends long lists', () async {
      await start();
      await connect();
      final many = [for (var i = 0; i < 20000; i++) phone.song('ABC'[i % 3])];
      phone.controls.playFrom(many, 19000);
      await until(() => desktop.engine.song != null, 'played');
      expect(desktop.player.queue.upNextCount, 999);
      await until(() => phone.controls.queue.upNextCount == 500);
    });
  });

  test('a recording does not make a device appear', () async {
    final port = await freePort();
    final ear = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final heard = <Uint8List>[];
    ear.listen((_) {
      if (ear.receive() case final d?) heard.add(d.data);
    });
    final other = await _Device.make(
      'Desktop',
      ['A'],
      port: await freePort(),
      otherPort: ear.port,
    );
    await until(() => heard.isNotEmpty, 'recorded');
    await other.close();
    final recording = heard.first;
    final phone = await _Device.make(
      'Phone',
      ['A'],
      port: port,
      otherPort: ear.port,
    );
    await until(() => heard.length > 1, 'started');
    for (var i = 0; i < 3; i++) {
      ear.send(recording, InternetAddress.loopbackIPv4, port);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(phone.remote.devices, isEmpty);
    ear.close();
    await phone.close();
  });

  test(
    'a song of another device can not be a file outside the folder',
    () async {
      final dir = Directory.systemTemp.createTempSync('outside');
      final root = '${dir.path.replaceAll('\\', '/')}/Music';
      Directory(root).createSync();
      final outside = File('${dir.path}/other.mp3');
      File('test/fixtures/untagged_cbr.mp3').copySync(outside.path);
      final before = outside.readAsBytesSync();
      final library = Library('$root/.data')..open(root);
      final player = PlayerController(_Engine(), library, '$root/.data');
      final app = AppModel(
        library,
        PlaylistStore(),
        player,
        Loudness(_NoMeter(), '$root/.data'),
        '$root/.data',
      );
      app.controls
        ..switchTo((_, [_ = const []]) {})
        ..show({
          'song': {
            'path': '../other.mp3\n#',
            'title': 'x',
            'artist': '',
            'album': '',
          },
          'playing': true,
          'positionMs': 0,
          'durationMs': 1,
          'shuffle': false,
          'repeat': 'off',
          'volume': null,
        });
      expect(app.controls.current!.path, '../other.mp3 #');
      final song = Song(
        path: '../other.mp3',
        title: 'x',
        size: 0,
        modifiedMs: 0,
      );
      expect(await app.editTags(song, {'title': 'changed'}), isNotNull);
      expect(outside.readAsBytesSync(), before);
      dir.deleteSync(recursive: true);
    },
  );

  test('knows the addresses of home networks', () {
    for (final a in ['10.1.2.3', '192.168.1.2', '172.16.0.1', '172.31.0.1']) {
      expect(isPrivate(InternetAddress(a)), isTrue, reason: a);
    }
    for (final a in ['8.8.8.8', '192.169.1.2', '172.32.0.1', '100.64.0.1']) {
      expect(isPrivate(InternetAddress(a)), isFalse, reason: a);
    }
  });

  group('link', () {
    late ServerSocket server;
    final secret = Uint8List.fromList(utf8.encode('one secret'));
    setUp(() async {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() => server.close());

    Future<(List<Object>, SecureLink)> listen() async {
      final got = <Object>[];
      final link = SecureLink(
        await server.first,
        secret,
        server: true,
        onMessage: got.add,
        onClosed: () => got.add('closed'),
      );
      return (got, link);
    }

    test('refuses a wrong secret', () async {
      final waiting = listen();
      var closed = false;
      final client = SecureLink(
        await Socket.connect(server.address, server.port),
        Uint8List.fromList(utf8.encode('another one')),
        server: false,
        onMessage: (_) => fail('opened'),
        onClosed: () => closed = true,
      )..send({'do': 'play'});
      final (got, _) = await waiting;
      await until(() => got.isNotEmpty && closed);
      expect(got, ['closed']);
      expect(client.closed, isTrue);
    });

    test('refuses a recording of an earlier connection', () async {
      // A server that only records what a real client says.
      final recorder = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final recorded = <int>[];
      recorder.listen((s) {
        s
          ..add(Uint8List(32))
          ..listen(recorded.addAll);
      });
      final client = SecureLink(
        await Socket.connect(recorder.address, recorder.port),
        secret,
        server: false,
        onMessage: (_) {},
        onClosed: () {},
      )..send({'do': 'play'});
      await until(() => recorded.length > 60);
      client.close();
      await recorder.close();
      expect(latin1.decode(recorded), isNot(contains('play')));

      final waiting = listen();
      final s = await Socket.connect(server.address, server.port);
      s
        ..listen((_) {}, onError: (_) {})
        ..add(recorded);
      s.done.ignore();
      final (got, _) = await waiting;
      await until(() => got.isNotEmpty);
      expect(got, ['closed']);
      s.destroy();
    });

    test('hangs up at once on who has no proof, on either side', () async {
      final waiting = listen();
      final s = await Socket.connect(server.address, server.port);
      final sent = <int>[];
      s
        ..listen(sent.addAll, onError: (_) {})
        ..add(KeyExchange().public)
        ..add(Uint8List(32));
      s.done.ignore();
      final watch = Stopwatch()..start();
      final (got, _) = await waiting;
      await until(() => got.isNotEmpty);
      expect(got, ['closed']);
      expect(sent.length, lessThanOrEqualTo(32)); // Only random bytes.
      s.destroy();

      final fake = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      fake.listen((s) {
        s.done.ignore();
        s
          ..listen((_) {}, onError: (_) {})
          ..add(Uint8List(32))
          ..add(KeyExchange().public)
          ..add(Uint8List(32));
      });
      var closed = false;
      SecureLink(
        await Socket.connect(fake.address, fake.port),
        secret,
        server: false,
        onMessage: (_) => fail('opened'),
        onClosed: () => closed = true,
      );
      await until(() => closed);
      expect(watch.elapsedMilliseconds, lessThan(2000));
      await fake.close();
    });

    for (final (what, wrong) in [
      ('is too long', [0, 0x80, 0, 17]), // A bit more than 8 MB.
      ('makes no sense', [0, 0, 0, 16, ...Uint8List(16)]),
    ]) {
      test('hangs up on a message that $what', () async {
        final waiting = listen();
        final s = await Socket.connect(server.address, server.port);
        final client = SecureLink(
          s,
          secret,
          server: false,
          onMessage: (_) {},
          onClosed: () {},
        );
        final (got, link) = await waiting;
        await until(() => client.proved && link.proved);
        s.add(wrong);
        await until(() => got.isNotEmpty);
        expect(got, ['closed']);
      });
    }

    test('the secret alone does not open a recording', () async {
      // Somebody in between, who passes everything on and keeps it.
      final between = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final toServer = <int>[], toClient = <int>[];
      final waiting = listen();
      between.listen((a) async {
        final b = await Socket.connect(server.address, server.port);
        a.done.ignore();
        b.done.ignore();
        a.listen((d) {
          toServer.addAll(d);
          b.add(d);
        }, onDone: b.destroy);
        b.listen((d) {
          toClient.addAll(d);
          a.add(d);
        }, onDone: a.destroy);
      });
      final client = SecureLink(
        await Socket.connect(between.address, between.port),
        secret,
        server: false,
        onMessage: (_) {},
        onClosed: () {},
      )..send({'do': 'play'});
      final (got, _) = await waiting;
      await until(() => got.isNotEmpty);
      expect(got.single, {'do': 'play'});
      client.close();
      await between.close();

      final said = [
        ...toClient.take(32),
        ...toServer.take(65),
        ...toClient.skip(32).take(65),
      ];
      final message = Uint8List.fromList(toServer.skip(65 + 4).toList());
      final first = Uint8List(12);
      // All that was sent, and the secret, but with another exchange.
      for (final shared in [
        <int>[],
        KeyExchange().sharedWith(Uint8List.fromList(said.sublist(32, 65)))!,
      ]) {
        final key = deriveKey(secret, 'to server', [...said, ...shared]);
        expect(unseal(key, first, message), isNull);
      }
    });
  });

  test('the key exchange gives the result of NIST', () {
    // The first of its P-256 examples for ECC CDH.
    final mine = KeyExchange.of(
      BigInt.parse(
        '7d7dc5f71eb29ddaf80d6214632eeae03d9058af1fb6d22ed80badb62bc1a534',
        radix: 16,
      ),
    );
    final other = hex(
      '02700c48f77f56584c5cc632ca65640db91b6bacce3a4df6b42ce7cc838833d287',
    );
    expect(
      mine.sharedWith(other),
      hex('46fc62106420ff012e54a434fbdd2d25ccc5852060561e68040dd7778997bd7b'),
    );
    expect(
      mine.public,
      hex('03ead218590119e8876b29146ff89ca61770c4edbbf97d38ce385ed281d8a6b230'),
    );
    final a = KeyExchange(), b = KeyExchange();
    expect(a.sharedWith(b.public), b.sharedWith(a.public));
    // None of these is a point.
    expect(a.sharedWith(Uint8List(33)), isNull);
    expect(a.sharedWith(hex('00')), isNull);
    expect(
      a.sharedWith(Uint8List.fromList([2, ...List.filled(32, 255)])),
      isNull,
    );
    expect(
      a.sharedWith(Uint8List.fromList([4, ...List.filled(64, 1)])),
      isNull,
    );
  });

  test('the encryption gives the result of RFC 8439, 2.8.2', () {
    // The tag is another than there, as nothing is sent along unencrypted. It is
    // what OpenSSL makes of the same.
    final key = Uint8List.fromList([for (var i = 0x80; i < 0xa0; i++) i]);
    final nonce = hex('070000004041424344454647');
    final text = Uint8List.fromList(
      ascii.encode(
        'Ladies and Gentlemen of the class of \'99: If I could offer you '
        'only one tip for the future, sunscreen would be it.',
      ),
    );
    final sealed = seal(key, nonce, text);
    expect(sealed.length, text.length + 16);
    expect(sealed.sublist(0, 16), hex('d31a8d34648e60db7b86afbc53ef7ec2'));
    expect(
      sealed.sublist(text.length),
      hex('6a23a4681fd59456aea1d29f82477216'),
    );
    expect(unseal(key, nonce, sealed), text);
    for (final i in [0, text.length, sealed.length - 1]) {
      final changed = Uint8List.fromList(sealed)..[i] ^= 1;
      expect(unseal(key, nonce, changed), isNull);
    }
    expect(unseal(key, nonce, Uint8List(5)), isNull);
  });

  group('secret', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('secret'));
    tearDown(() => dir.deleteSync(recursive: true));
    File file(String name) => File('${dir.path}/Config/$name.txt');

    test('is made once, and is in the music folder', () {
      final a = RemoteSecret()..open(dir.path);
      expect(a.value, isNull);
      a.ensure();
      expect(a.value!.length, 44);
      expect(file('remote-secret').readAsStringSync(), '${a.value}\n0\n');
      final b = RemoteSecret()
        ..open(dir.path)
        ..ensure();
      expect(b.value, a.value);
      a.dispose();
      b.dispose();
    });

    test('devices that each made one agree after a sync', () {
      final values = <String?>[];
      final one = 'a' * 32, two = 'b' * 32;
      for (final (mine, theirs) in [(one, two), (two, one)]) {
        file('x').parent.createSync();
        file('remote-secret').writeAsStringSync(mine);
        final conflict = file('remote-secret.sync-conflict-20260101-1-ABC')
          ..writeAsStringSync(theirs);
        final s = RemoteSecret()..open(dir.path);
        values.add(s.value);
        expect(conflict.existsSync(), isFalse);
        expect(file('remote-secret').readAsStringSync().trim(), s.value);
        s.dispose();
      }
      expect(values, [one, one]);
    });

    test('a replaced one does not come back', () {
      final old = 'a' * 32;
      file('x').parent.createSync();
      file('remote-secret').writeAsStringSync('$old\n'); // As 1.19.0 wrote it.
      final s = RemoteSecret()..open(dir.path);
      expect(s.value, old);
      s.replace();
      final made = s.value!;
      expect(made, isNot(old));
      // Another device had the old one, on either side of the conflict.
      final conflict = file('remote-secret.sync-conflict-20260101-1-ABC')
        ..writeAsStringSync('$old\n');
      s.reload();
      expect(s.value, made);
      expect(conflict.existsSync(), isFalse);
      final now = file('remote-secret').readAsStringSync();
      file('remote-secret').writeAsStringSync('$old\n');
      conflict.writeAsStringSync(now);
      s.reload();
      expect(s.value, made);
      expect(file('remote-secret').readAsStringSync(), now);
      s.dispose();
    });

    test('one that somebody made up is replaced', () {
      file('x').parent.createSync();
      file('remote-secret').writeAsStringSync('ilovemusic123456\n');
      final s = RemoteSecret()..open(dir.path);
      expect(s.value, isNull);
      s.ensure();
      expect(s.value!.length, 44);
      s.dispose();
    });
  });
}
