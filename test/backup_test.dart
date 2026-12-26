import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/backup.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/zip.dart';

void main() {
  late Directory dir;
  late PlaylistStore store;
  late String root;
  List<PlaylistEntry> list(String paths) => [
    for (final p in paths.split(' ')) PlaylistEntry('$p.mp3', label: p),
  ];
  String paths(String name) => [
    for (final e in store.named(name)!.entries) e.path.replaceAll('.mp3', ''),
  ].join(' ');
  List<String> names() => [for (final p in store.playlists) p.name];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('backup');
    root = dir.path.replaceAll('\\', '/');
    store = PlaylistStore()..open(root);
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  test('comes back the same from a ZIP', () {
    final b = Backup.fromZip(
      Backup(
        playlists: {'Zoë 音楽': list('b a'), 'Alpha': list('c'), 'Empty': []},
        settings: {'accent': 'purple'},
        later: ['some söng'],
        loudness: {
          'a.mp3': [1, 2, -9.5, -1.0],
        },
      ).toZip(),
      root,
    );
    expect(b.playlists.keys, ['Zoë 音楽', 'Alpha', 'Empty']);
    expect(
      [for (final e in b.playlists['Zoë 音楽']!) e.path],
      ['b.mp3', 'a.mp3'],
    );
    expect(b.playlists['Zoë 音楽']!.first.label, 'b');
    expect(b.settings, {'accent': 'purple'});
    expect(b.later, ['some söng']);
    expect(b.loudness['a.mp3'], [1, 2, -9.5, -1.0]);
  });

  test('other programs can exchange ZIPs with it', () {
    final zip = File('${dir.path}/a.zip')
      ..writeAsBytesSync(Backup(playlists: {'Zoë': list('a')}).toZip());
    // Windows has its own copy of tar, which reads and writes ZIPs.
    final tar = '${Platform.environment['SystemRoot']}\\System32\\tar.exe';
    void run(List<String> args) {
      final r = Process.runSync(tar, args, workingDirectory: dir.path);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }

    Directory('${dir.path}/wrapped').createSync();
    run(['-xf', zip.path, '-C', 'wrapped']);
    expect(File('${dir.path}/wrapped/Playlists/Zoë.m3u8').existsSync(), true);
    run(['-a', '-cf', 'b.zip', 'wrapped']);
    final b = Backup.fromZip(File('${dir.path}/b.zip').readAsBytesSync(), root);
    expect(b.playlists.values.single.single.path, 'a.mp3');
  }, testOn: 'windows');

  test('refuses anything else', () {
    void refused(List<int> bytes) => expect(
      () => Backup.fromZip(Uint8List.fromList(bytes), root),
      throwsFormatException,
    );
    refused([]);
    refused(utf8.encode('not a zip' * 20));
    refused(
      writeZip({
        'photo.jpg': [1, 2, 3],
      }),
    );
    final good = Backup(playlists: {'A': list('a b c')}).toZip();
    refused(good.sublist(0, good.length - 30));
    refused([...good]..[50] ^= 0xFF);
    expect(
      () => readZip(writeZip({'big': Uint8List(100000)}), limit: 1000),
      throwsFormatException,
    );
  });

  test('names in a ZIP can\'t reach outside the playlist folder', () {
    final m3u = utf8.encode('../a.mp3\n');
    final b = Backup.fromZip(
      writeZip({
        '../../evil.m3u8': m3u,
        r'..\..\worse.m3u8': m3u,
        'Playlists/a:b.m3u8': m3u,
        '__MACOSX/Playlists/._x.m3u8': m3u,
      }),
      root,
    );
    expect(b.playlists.keys, unorderedEquals(['evil', 'worse']));
  });

  test('keeps folders and the archive', () {
    final b = Backup.fromZip(
      Backup(
        playlists: {'A': list('a'), 'B': list('b'), 'C': list('c')},
        places: {'A': 'Gym', 'B': 'Archive/Gym', 'C': ''},
      ).toZip(),
      root,
    );
    store.restore(b.playlists, places: b.places, replace: false);
    expect(store.named('A')!.place, 'Gym');
    expect(store.named('B')!.place, 'Archive/Gym');
    expect(store.named('C')!.place, '');
    expect([paths('A'), paths('B'), paths('C')], ['a', 'b', 'c']);
  });

  test('keeps the place of folders', () {
    store.restore({'A': list('a'), 'B': list('b')}, replace: false);
    store.moveToFolder(store.named('B')!, 'Gym');
    store.moveFolder('Gym');
    expect(store.order, ['A', 'B', 'Gym/']);
    final b = Backup.fromZip(
      Backup(
        playlists: {for (final p in store.all) p.name: p.entries},
        places: {for (final p in store.all) p.name: p.place},
        order: store.order,
      ).toZip(),
      root,
    );
    store.delete(store.named('B')!);
    store.removeFolder('Gym');
    store.restore(b.playlists, places: b.places, order: b.order, replace: true);
    expect(store.top, [store.named('A'), 'Gym']);
    expect(store.named('B')!.folder, 'Gym');
  });

  test('merging adds, replacing overwrites, neither deletes', () {
    final incoming = {'New': list('x'), 'mix': list('c b'), 'Same': list('s')};
    void reset() {
      store.restore({
        'Mine': list('m'), 'Same': list('s'), 'Mix': list('a b'), //
      }, replace: true);
      if (store.named('New') case final p?) store.delete(p);
    }

    reset();
    expect(store.differing(incoming), ['Mix']);
    store.restore(incoming, replace: false);
    expect(names(), ['Mine', 'Same', 'Mix', 'New']);
    expect(paths('Mix'), 'a b c');
    expect(paths('New'), 'x');

    reset();
    store.restore(incoming, replace: true);
    expect(names(), ['New', 'Mix', 'Same', 'Mine']);
    expect(paths('Mix'), 'c b');
    expect(paths('Mine'), 'm');
  });
}
