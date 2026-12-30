import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/library.dart';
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
    store.now = () => DateTime.utc(2026, 3, 4, 5, 6, 7, 89);
    store.create('Mix', [
      Song(path: 'Björk/a #1.mp3', title: 'A', artist: 'B', durationMs: 61000),
    ]);
    expect(
      file('Mix.m3u8').readAsStringSync(),
      '#EXTM3U\n#ADDED:2026-03-04T05:06:07.000Z\n'
      '#EXTINF:61,B - A\n../Björk/a #1.mp3\n',
    );
    expect(paths('Mix'), ['Björk/a #1.mp3']);
  });

  test('knows songs whose accents a Mac writes in its own way', () {
    // "ú" as one character, and as a "u" with an accent after it.
    const windows = 'Danny Ocean - Me Reh\u00faso.m4a';
    const mac = 'Danny Ocean - Me Rehu\u0301so.m4a';
    expect(windows, isNot(mac));
    File('${dir.path}/$mac')
        .writeAsBytesSync(File('test/fixtures/a.m4a').readAsBytesSync());
    file('Commuting.m3u8')
      ..createSync(recursive: true)
      ..writeAsStringSync('../$windows\n');
    store.reload();
    final library = Library('${dir.path}/.data')
      ..open(dir.path.replaceAll('\\', '/'));
    addTearDown(library.dispose);
    return library.refresh().then((_) {
      final here = library.songs.single;
      expect(library.find(windows), here);
      expect(library.find(mac), here);
      expect(library.find(windows.toUpperCase()), here);
      expect(library.find('Danny Ocean - Me Rehuso.m4a'), null);
      expect(File(library.absolute(here)).existsSync(), true);

      // It isn't added again, and other devices get the usual spelling.
      final p = store.named('Commuting')!;
      expect(PlaylistStore.countIn(p, [here]), 1);
      expect(store.add(p, [here]), 0);
      store.setLiked([here], true);
      expect(store.isLiked(here), true);
      expect(paths('Liked'), [windows]);
      store.remove(p, [here]);
      expect(paths('Commuting'), isEmpty);
    });
  });

  test('keeps the order of playlists that have accents', () {
    file('Cafe\u0301.m3u8').createSync(recursive: true);
    file('Aaa.m3u8').createSync();
    file('Zzz.m3u8').createSync();
    file('order.txt').writeAsStringSync('Zzz\nCaf\u00e9\nAaa\n');
    store.reload();
    expect(store.playlists.map((p) => p.name), ['Zzz', 'Cafe\u0301', 'Aaa']);
    store.movePlaylist('Zzz');
    expect(file('order.txt').readAsStringSync(), 'Caf\u00e9\nAaa\nZzz\n');
    expect(store.nameProblem('Caf\u00e9'), isNot(null));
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

  test('keeps when songs were added', () {
    DateTime? added(String path) =>
        store.named('Mix')!.entries.firstWhere((e) => e.path == path).added;
    Directory('${dir.path}/Playlists').createSync();
    file('Mix.m3u8')
        .writeAsStringSync('#ADDED:nonsense\n../old.mp3\n../older.mp3\n');
    store.reload();
    final first = DateTime.utc(2026, 1, 2), second = DateTime.utc(2026, 2, 3);
    store.now = () => first;
    store.add(store.named('Mix')!, [song('a.mp3')]);
    store.now = () => second;
    store.add(store.named('Mix')!, [song('a.mp3'), song('b.mp3')]);
    expect(added('old.mp3'), isNull);
    expect(added('older.mp3'), isNull);
    expect(added('a.mp3'), first);
    expect(added('b.mp3'), second);
    store.move(store.named('Mix')!, 2, 0);
    store.moveToFolder(store.named('Mix')!, 'Folder');
    store.replace(song('a.mp3'), song('better.mp3'));
    expect(paths('Mix').first, 'better.mp3');
    expect(added('better.mp3'), first);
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
    store.movePlaylist('a');
    expect(names(), ['b', 'c', 'a']);
    store.rename(store.named('c')!, 'Z');
    expect(names(), ['b', 'Z', 'a']);
    store.create('0 new');
    expect(names(), ['b', 'Z', 'a', '0 new']);
    store.movePlaylist('0 new', before: 'b');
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

  group('folders and the archive', () {
    List<String> names(List<Playlist> l) => [for (final p in l) p.name];

    test('keep the paths in the files right', () {
      store.create('Mix', [song('Rock/a.mp3')]);
      store.moveToFolder(store.named('Mix')!, 'Gym');
      expect(file('Mix.m3u8').existsSync(), isFalse);
      expect(
        file('Gym/Mix.m3u8').readAsStringSync(),
        contains('\n../../Rock/a.mp3\n'),
      );
      expect(paths('Mix'), ['Rock/a.mp3']);
      store.archive(store.named('Mix')!);
      expect(
        file('Archive/Gym/Mix.m3u8').readAsStringSync(),
        contains('\n../../../Rock/a.mp3\n'),
      );
      expect(store.playlists, isEmpty);
      expect(names(store.archived), ['Mix']);
      expect(store.folders, ['Gym']);
      expect(paths('Mix'), ['Rock/a.mp3']);
      store.add(store.named('Mix')!, [song('b.mp3')]);
      store.unarchive(store.named('Mix')!);
      expect(store.named('Mix')!.folder, 'Gym');
      expect(paths('Mix'), ['Rock/a.mp3', 'b.mp3']);
      expect(file('Mix.m3u8').parent.parent.listSync(), hasLength(1));
      expect(
        Directory('${dir.path}/Playlists/Archive/Gym').existsSync(),
        false,
      );
    });

    test('are listed in order, also after a restore', () {
      for (final n in ['a', 'b', 'c', 'd']) {
        store.create(n);
      }
      store.movePlaylist('d', folder: 'Gym');
      store.movePlaylist('c', folder: 'Gym', before: 'd');
      expect(names(store.playlists), ['c', 'd', 'a', 'b']);
      store.movePlaylist('b', before: 'a');
      store.archive(store.named('b')!);
      store.movePlaylist('d', folder: 'Gym', before: 'c');
      store.unarchive(store.named('b')!);
      expect(names(store.playlists), ['d', 'c', 'b', 'a']);
      expect(names(store.inFolder('Gym')), ['d', 'c']);
    });

    test('folders have a place among the playlists', () {
      List<String> top() => [for (final i in store.top) PlaylistStore.keyOf(i)];
      for (final n in ['a', 'b']) {
        store.create(n);
      }
      store.create('g', [], 'Gym');
      store.createFolder('Zoo');
      expect(top(), ['Gym/', 'Zoo/', 'a', 'b']);
      store.moveFolder('Gym', before: 'b');
      expect(top(), ['Zoo/', 'a', 'Gym/', 'b']);
      expect(names(store.playlists), ['a', 'g', 'b']);
      store.moveFolder('Zoo');
      store.movePlaylist('b', before: 'Gym/');
      expect(top(), ['a', 'b', 'Gym/', 'Zoo/']);
      store.renameFolder('Gym', 'Sport');
      expect(top(), ['a', 'b', 'Sport/', 'Zoo/']);
      store.removeFolder('Zoo');
      store.reload();
      expect(top(), ['a', 'b', 'Sport/']);
    });

    test('can be renamed and removed without losing playlists', () {
      store.create('a', [song('x')], 'Gym');
      store.create('b', [song('y')], 'Gym');
      store.archive(store.named('b')!);
      store.renameFolder('Gym', 'Sport');
      expect(store.folders, ['Sport']);
      expect(store.named('b')!.folder, 'Sport');
      expect(paths('b'), ['y']);
      store.removeFolder('Sport');
      expect(store.folders, isEmpty);
      expect(store.named('a')!.folder, '');
      expect(paths('a'), ['x']);
      expect(store.named('b')!.archived, isTrue);
      store.unarchive(store.named('b')!);
      expect(names(store.playlists), ['a', 'b']);
    });

    test('names are only used once', () {
      store.create('Mix', [song('a')], 'Gym');
      expect(store.nameProblem('mix'), contains('already'));
      store.archive(store.named('Mix')!);
      expect(store.nameProblem('mix'), contains('archive'));
      expect(store.folderProblem('gym'), isNotNull);
      expect(store.folderProblem('archive'), isNotNull);
      expect(store.folderProblem('Gym', renaming: 'Gym'), isNull);
    });

    test('importing into an archived playlist brings it back', () {
      store.create('Mix', [song('a')]);
      store.archive(store.named('Mix')!);
      store.addMissing('Mix', [song('b')]);
      expect(store.named('Mix')!.archived, isFalse);
      expect(paths('Mix'), ['a', 'b']);
    });

    test('likes keep working while Liked is archived', () {
      store.setLiked([song('a')], true);
      store.archive(store.named('Liked')!);
      store.setLiked([song('b')], true);
      expect(store.isLiked(song('a')) && store.isLiked(song('b')), isTrue);
      expect(store.named('Liked')!.archived, isTrue);
    });

    test('replacing a song reaches the archive', () {
      store.create('Mix', [song('a')], 'Gym');
      store.archive(store.named('Mix')!);
      store.replace(song('a'), song('b'));
      expect(paths('Mix'), ['b']);
    });

    test('a playlist moved here and changed elsewhere can be merged', () {
      store.create('Mix', [song('a')], 'Gym');
      file('Mix.m3u8').writeAsStringSync('../a\n../b\n'); // Synced back in.
      store.reload();
      expect(store.conflicts.single.name, 'Mix');
      // Neither version may get lost by moving one over the other.
      expect(
        () => store.moveToFolder(store.named('Mix')!, 'Gym'),
        throwsA(isA<FileSystemException>()),
      );
      store.resolveMerge(store.conflicts.single);
      expect(store.conflicts, isEmpty);
      expect(paths('Mix'), ['a', 'b']);
    });

    test('notices what another device does in a folder', () async {
      store.createFolder('Gym');
      file('Gym/New.m3u8').writeAsStringSync('../../a.mp3\n');
      for (var i = 0; i < 50 && store.named('New') == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(paths('New'), ['a.mp3']);
      expect(store.named('New')!.folder, 'Gym');
    });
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

  test('leaves no temporary files behind', () {
    store.create('Mix', [song('a.mp3')]);
    expect(Directory('${dir.path}/Playlists').listSync(), hasLength(1));
  });
}
