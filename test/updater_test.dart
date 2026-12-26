import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/updater.dart';
import 'package:music_player/core/zip.dart';
import 'package:music_player/version.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('update'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the version is the one in pubspec.yaml', () {
    final spec = File('pubspec.yaml').readAsStringSync();
    expect(spec, contains(RegExp('^version: $appVersion\\+', multiLine: true)));
  });

  test('compares versions', () {
    for (final (a, b, newer) in [
      ('1.2.1', '1.2.0', true), ('1.10.0', '1.9.9', true), //
      ('2.0', '1.9.9', true), ('1.2.0', '1.2.0', false),
      ('1.2.0', '1.3.0', false), ('nonsense', '1.0.0', false),
    ]) {
      expect(isNewer(a, b), newer, reason: '$a > $b');
    }
  });

  group('with a server', () {
    late HttpServer server;
    late List<String> asked;
    late Object release;
    final data = Uint8List.fromList(List.generate(300000, (i) => i % 251));

    setUp(() async {
      asked = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = 'http://127.0.0.1:${server.port}';
      release = {
        'tag_name': 'v1.3.0',
        'html_url': '$base/release',
        'assets': [
          {'name': 'other', 'size': 1, 'browser_download_url': '$base/other'},
          {
            'name': 'app.zip',
            'size': data.length,
            'browser_download_url': '$base/file',
          },
        ],
      };
      server.listen((r) {
        asked.add(r.uri.path);
        if (r.uri.path == '/file') {
          r.response.add(data);
        } else if (release is int) {
          r.response.statusCode = release as int;
        } else {
          r.response.write(jsonEncode(release));
        }
        r.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Updater updater(
      Future<bool> Function(File) install, {
      String version = '1.2.0',
    }) => Updater(
      version: version,
      asset: 'app.zip',
      dataDir: dir.path,
      install: install,
      feed: Uri.parse('http://127.0.0.1:${server.port}/latest'),
    );

    test('downloads only once the user wants it', () async {
      List<int>? got;
      final u = updater((f) async {
        got = f.readAsBytesSync();
        return true;
      });
      expect(await u.check(), null);
      expect((u.stage, u.latest), (UpdateStage.available, '1.3.0'));
      expect(asked, ['/latest']);
      expect((u.page!.path, u.download!.path), ('/release', '/file'));
      expect(dir.listSync(), isEmpty);

      expect(await u.update(), null);
      expect(got, data);
      expect(u.stage, UpdateStage.installed);
      expect(u.progress, closeTo(1, 0.02));
      expect(dir.listSync(), isEmpty); // The download is gone again.
      await u.check(); // Nothing more to do until the restart.
      expect(asked, ['/latest', '/file']);
      u.dispose();
    });

    test('says no more than it has to', () async {
      final u = updater((_) async => fail('not asked for'), version: '1.3.0');
      expect(await u.check(), null);
      expect(u.stage, UpdateStage.none);
      release = {'tag_name': 'v9.0.0', 'assets': <Object>[]};
      expect(await u.check(), null);
      expect(u.stage, UpdateStage.none); // Not made for this system.
      release = 404;
      expect(await u.check(), 'GitHub answered with 404.');
      release = 'nonsense';
      expect(await u.check(), null);
      await server.close(force: true);
      expect(await u.check(), 'Couldn\'t reach GitHub.');
      u.dispose();
    });

    test('can be tried again after a refusal or a problem', () async {
      final answers = <Future<bool> Function()>[
        () async => false,
        () async => throw const UpdateException('No.'),
        () async => true,
      ];
      final u = updater((_) => answers.removeAt(0)());
      await u.check();
      expect(await u.update(), null);
      expect(u.stage, UpdateStage.available);
      expect(await u.update(), 'No.');
      expect(u.stage, UpdateStage.available);
      expect(await u.update(), null);
      expect(u.stage, UpdateStage.installed);
      u.dispose();
    });

    test('never links to somewhere else', () async {
      final u = updater((_) async => true);
      for (final page in ['https://example.com/x', 'javascript:x', '']) {
        (release as Map)['html_url'] = page;
        expect(await u.check(), null);
        expect((u.stage, u.page), (UpdateStage.available, null));
      }
      u.dispose();
    });

    test('never downloads from somewhere else', () async {
      release = {
        'tag_name': 'v1.3.0',
        'assets': [
          {
            'name': 'app.zip',
            'size': 1,
            'browser_download_url': 'https://example.com/app.zip',
          },
        ],
      };
      final u = updater((_) async => true);
      expect(await u.check(), isNotNull);
      expect(u.stage, UpdateStage.none);
      u.dispose();
    });
  });

  group('putting it in place', () {
    late Directory app;
    File file(String name) => File('${app.path}/$name');
    File zip(Map<String, String> files) =>
        File('${dir.path}/x.zip')..writeAsBytesSync(
          writeZip({
            for (final e in files.entries)
              'Music Player/${e.key}': utf8.encode(e.value),
          }),
        );
    const needed = {
      'music_player.exe': 'new exe',
      'flutter_windows.dll': 'same',
      'data/app.so': 'new code',
    };
    Map<String, String> contents() => {
      for (final f in app.listSync(recursive: true).whereType<File>())
        f.path.substring(app.path.length + 1).replaceAll('\\', '/'): f
            .readAsStringSync(),
    };

    setUp(() {
      app = Directory('${dir.path}/app')..createSync();
      file('data/app.so').createSync(recursive: true);
      file('music_player.exe').writeAsStringSync('old exe');
      file('flutter_windows.dll').writeAsStringSync('same');
      file('data/app.so').writeAsStringSync('old code');
      file('mine.txt').writeAsStringSync('mine');
    });

    test('replaces what changed and adds what is new', () async {
      await installZip(zip({...needed, 'data/more/x': 'x'}), app.path);
      final now = contents();
      final old = now.keys.where((k) => k.contains('.old-')).toList();
      expect(old, hasLength(2));
      expect(removeLeftovers(app.path), isTrue);
      expect(removeLeftovers(app.path), isFalse);
      expect(contents(), {...needed, 'data/more/x': 'x', 'mine.txt': 'mine'});
    });

    test('goes back to the old version if anything fails', () async {
      final before = contents();
      // A folder is in the way of the last file.
      Directory('${app.path}/z').createSync();
      await expectLater(
        installZip(zip({...needed, 'z': 'z'}), app.path),
        throwsA(isA<FileSystemException>()),
      );
      expect(contents(), before);
    });

    test('refuses a ZIP that isn\'t the app, or leaves its folder', () async {
      final before = contents();
      for (final files in [
        {'music_player.exe': 'x'},
        {...needed, '../../evil.txt': 'x'},
        {...needed, 'C:/evil.txt': 'x'},
      ]) {
        await expectLater(
          installZip(zip(files), app.path),
          throwsFormatException,
        );
      }
      expect(contents(), before);
      expect(File('${dir.path}/evil.txt').existsSync(), false);
    });
  });
}
