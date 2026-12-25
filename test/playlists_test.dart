import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/song.dart';

void main() {
  late Directory dir;
  late PlaylistStore store;
  Song song(String path) => Song(path: path, title: baseTitle(path));
  File file(String name) => File('${dir.path}/Playlists/$name');
  List<String> paths(String name) => [
    for (final e in store.named(name)!.entries) e.path,
  ];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pl');
    store = PlaylistStore()..open(dir.path.replaceAll('\\', '/'));
  });
  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  test('writes relative, portable paths', () {
    store.create('Mix', [
      Song(path: 'Björk/a #1.mp3', title: 'A', artist: 'B', durationMs: 61000),
    ]);
    expect(
      file('Mix.m3u8').readAsStringSync(),
      '#EXTM3U\n#EXTINF:61,B - A\n../Björk/a #1.mp3\n',
    );
    expect(paths('Mix'), ['Björk/a #1.mp3']);
  });

  test('reads playlists made by other programs', () {
    const text =
        '\ufeff#EXTM3U\r\n#EXTINF:12,X - Y\r\n..\\Rock\\y.mp3\r\n'
        'C:\\Music\\z.mp3\r\n./in.mp3\r\nhttp://radio/x\r\n';
    final entries = parseM3u(text, 'C:/Music');
    expect(entries.map((e) => e.path), [
      'Rock/y.mp3',
      'z.mp3',
      'Playlists/in.mp3',
      'http://radio/x',
    ]);
    expect(entries.first.label, 'X - Y');
    expect(
      parseM3u(formatM3u(entries), 'C:/Music').map((e) => e.path),
      entries.map((e) => e.path),
    );
  });

  test('an edit keeps changes that synced in unnoticed', () {
    final shown = store.create('Mix', [song('a.mp3'), song('b.mp3')]);
    file('Mix.m3u8').writeAsStringSync('../new.mp3\n../a.mp3\n../b.mp3\n');
    store.removeAt(shown, {0}); // The user removes a.mp3.
    expect(paths('Mix'), ['new.mp3', 'b.mp3']);
    store.add(shown, [song('c.mp3')]);
    expect(paths('Mix'), ['new.mp3', 'b.mp3', 'c.mp3']);
  });

  test('moves and removes the right one of duplicate songs', () {
    // Another program may have put a song in twice.
    store.create('Mix');
    file('Mix.m3u8')
        .writeAsStringSync('../a.mp3\n../b.mp3\n../a.mp3\n../c.mp3\n');
    store.reload();
    final p = store.named('Mix')!;
    store.move(p, 2, 0);
    expect(paths('Mix'), ['a.mp3', 'a.mp3', 'b.mp3', 'c.mp3']);
    store.move(store.named('Mix')!, 0, 3);
    expect(paths('Mix'), ['a.mp3', 'b.mp3', 'c.mp3', 'a.mp3']);
    store.removeAt(store.named('Mix')!, {0});
    expect(paths('Mix'), ['b.mp3', 'c.mp3', 'a.mp3']);
  });

  test('never adds a song twice', () {
    final p = store.create('Mix', [song('a'), song('b'), song('a')]);
    expect(paths('Mix'), ['a', 'b']);
    expect(store.add(p, [song('b'), song('c'), song('c')]), 1);
    expect(paths('Mix'), ['a', 'b', 'c']);
    expect(store.add(p, [song('a')]), 0);
    // Also if it just arrived from another device.
    file('Mix.m3u8').writeAsStringSync('../a\n../new\n');
    expect(store.add(p, [song('new')]), 0);
    expect(paths('Mix'), ['a', 'new']);
  });

  test('keeps playlists in the order they were dragged into', () {
    List<String> names() => [for (final p in store.playlists) p.name];
    for (final n in ['b', 'c', 'a']) {
      store.create(n);
    }
    expect(names(), ['a', 'b', 'c']);
    store.movePlaylist('a', 2);
    expect(names(), ['b', 'c', 'a']);
    store.rename(store.named('c')!, 'Z');
    expect(names(), ['b', 'Z', 'a']);
    store.create('0 new');
    expect(names(), ['b', 'Z', 'a', '0 new']);
    store.movePlaylist('0 new', 0);
    store.delete(store.named('Z')!);
    store.reload();
    expect(names(), ['0 new', 'b', 'a']);
  });

  test('drags one or several songs to a new place', () {
    void reset() => store.playlists.any((p) => p.name == 'Mix')
        ? file('Mix.m3u8').writeAsStringSync('../a\n../b\n../c\n../d\n')
        : store.create('Mix', [for (final s in 'abcd'.split('')) song(s)]);
    for (final (moving, before, result) in [
      ({0}, 2, 'bacd'),
      ({0}, 4, 'bcda'),
      ({3}, 0, 'dabc'),
      ({1}, 1, 'abcd'),
      ({1}, 2, 'abcd'),
      ({0, 2}, 4, 'bdac'),
      ({1, 3}, 0, 'bdac'),
      ({1, 2}, 2, 'abcd'),
    ]) {
      reset();
      store.reload();
      store.moveBefore(store.named('Mix')!, moving, before);
      expect(paths('Mix').join(), result, reason: '$moving before $before');
    }
  });

  test('an import adds only what a playlist lacks', () {
    store.addMissing('Road: trip?', [song('a.mp3')]);
    expect(paths('Road trip'), ['a.mp3']);
    store.addMissing('road trip', [song('a.mp3'), song('b.mp3')]);
    expect(paths('Road trip'), ['a.mp3', 'b.mp3']);
    store.addMissing('...', [song('a.mp3')]);
    expect(paths('Imported playlist'), ['a.mp3']);
  });

  group('Syncthing conflicts', () {
    const other = 'Mix.sync-conflict-20261224-101010-ABCDEFG.m3u8';
    setUp(() {
      store.create('Mix', [song('a.mp3'), song('b.mp3')]);
      file(other).writeAsStringSync('../c.mp3\n../a.mp3\n');
      store.reload();
    });

    test('are detected, not shown as playlists', () {
      expect(store.playlists.map((p) => p.name), ['Mix']);
      expect(store.conflicts.single.name, 'Mix');
    });
    test('merge', () {
      store.resolveMerge(store.conflicts.single);
      expect(paths('Mix'), ['a.mp3', 'b.mp3', 'c.mp3']);
      expect(file(other).existsSync(), isFalse);
      expect(store.conflicts, isEmpty);
    });
    test('use other', () {
      store.resolveUseOther(store.conflicts.single);
      expect(paths('Mix'), ['c.mp3', 'a.mp3']);
    });
    test('keep current', () {
      store.resolveKeepCurrent(store.conflicts.single);
      expect(paths('Mix'), ['a.mp3', 'b.mp3']);
      expect(store.conflicts, isEmpty);
    });
  });

  test('rejects names that break on another system', () {
    store.create('Mix');
    for (final bad in ['', 'a/b', 'what?', 'CON', 'dot.', '.hidden', 'mix']) {
      expect(store.nameProblem(bad), isNotNull, reason: bad);
    }
    expect(store.nameProblem('Été 2026 (chill)'), isNull);
  });

  test('keeps songs to download later, from every device', () {
    expect(store.addLater('  that  song\nfrom the café '), true);
    expect(store.addLater('Second'), true);
    expect(store.addLater('SECOND'), false);
    expect(store.addLater('  '), false);
    expect(store.later, ['that song from the café', 'Second']);
    expect(store.playlists, isEmpty);

    // Another device added one before the two had synced.
    final other = file(
      'download-later.sync-conflict-20260101-120000-ABCDEFG.txt',
    )..writeAsStringSync('Second\nThird\n');
    store.reload();
    expect(store.later, ['that song from the café', 'Second', 'Third']);
    expect(other.existsSync(), false);

    store.removeLater('Second');
    expect(
      file('download-later.txt').readAsStringSync(),
      'that song from the café\nThird\n',
    );
  });

  test('leaves no temporary files behind', () {
    store.create('Mix', [song('a.mp3')]);
    expect(Directory('${dir.path}/Playlists').listSync(), hasLength(1));
  });
}
