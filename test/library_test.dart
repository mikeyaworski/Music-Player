import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/library.dart';

void main() {
  late Directory dir;
  void put(String fixture, String to) {
    final f = File('${dir.path}/$to')..parent.createSync(recursive: true);
    File('test/fixtures/$fixture').copySync(f.path);
  }

  setUp(() => dir = Directory.systemTemp.createTempSync('lib'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('indexes nested folders and skips what is not music', () {
    put('v24.mp3', 'Artist/Album/one.mp3');
    put('untagged_cbr.mp3', 'My Song.MP3');
    put('v24.mp3', '.stversions/old.mp3');
    put('v24.mp3', 'one.sync-conflict-20260101-101010-ABCDEFG.mp3');
    File('${dir.path}/notes.txt').writeAsStringSync('x');
    final r = scanFolder(dir.path);
    expect(r.songs.map((s) => s.path), ['Artist/Album/one.mp3', 'My Song.MP3']);
    expect(r.songs.last.title, 'My Song');
    expect(r.added, 2);
  });

  test('finds added, changed and removed songs', () {
    put('v24.mp3', 'a.mp3');
    put('v24.mp3', 'b.mp3');
    final first = scanFolder(dir.path).songs;
    File('${dir.path}/a.mp3').deleteSync();
    put('untagged_cbr.mp3', 'b.mp3');
    put('v24.mp3', 'c.mp3');
    final r = scanFolder(dir.path, reusable: first, previous: first);
    expect((r.added, r.updated, r.removed), (1, 1, 1));
    expect(r.songs.first.title, 'b');
  });

  test('a missing music folder is an error, not an empty library', () {
    expect(
      () => scanFolder('${dir.path}/gone'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('keeps the index across restarts and per folder', () async {
    put('v24.mp3', 'music/a.mp3');
    final lib = Library('${dir.path}/data')..open('${dir.path}/music');
    await lib.refresh();
    final again = Library('${dir.path}/data')..open('${dir.path}/music');
    expect(again.songs.single.artist, 'Björk');
    expect(again.find('A.MP3'), isNotNull);
    again.open('${dir.path}/other');
    expect(again.songs, isEmpty);
  });
}
