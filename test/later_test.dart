import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/later.dart';
import 'package:music_player/core/song.dart';

void main() {
  test('recognizes songs that are already downloaded', () {
    final finder = SongFinder([
      Song(
        path: '1',
        title: 'Bohemian Rhapsody - Remastered 2011',
        artist: 'Queen',
      ),
      Song(path: '2', title: "Don't Stop Me Now (Live)", artist: 'Queen'),
      Song(path: '3', title: 'Jóga', artist: 'Björk', album: 'Homogenic'),
      Song(path: '4', title: 'Van Morrison - Brown Eyed Girl'),
      Song(path: '5', title: 'Love Story', artist: 'Taylor Swift'),
      Song(path: '6', title: 'Hello', artist: 'Adele'),
      Song(path: '7', title: 'Under Pressure', artist: 'Queen, David Bowie'),
    ]);
    for (final (typed, path) in [
      ('bohemian rhapsody', '1'), ('Queen - Bohemian Rhapsody', '1'), //
      ('that bohemian rhapsody song by queen', '1'),
      ('Queen – Don’t Stop Me Now (Official Video)', '2'),
      ('joga bjork', '3'), ('brown eyed girl', '4'), ('hello adele', '6'),
      ('queen under pressure', '7'),
      // Not the same song, or too vague to tell.
      ('love', null), ('queen', null), ('hello goodbye the beatles', null),
      ('love story indila', null), ('stop', null), ('?', null),
    ]) {
      expect(finder.find(typed)?.path, path, reason: typed);
    }
  });

  test('keeps songs to download later, from every device', () {
    final dir = Directory.systemTemp.createTempSync('later');
    final list = LaterList()..open(dir.path.replaceAll('\\', '/'));
    addTearDown(() {
      list.dispose();
      dir.deleteSync(recursive: true);
    });
    File file(String name) => File('${dir.path}/Config/$name');
    expect(dir.listSync(), isEmpty); // No folder until it is needed.

    expect(list.add(['  that  song\nfrom the café ']), true);
    expect(list.add(['Second']), true);
    expect(list.add(['SECOND', '  ']), false);
    expect(list.songs, ['that song from the café', 'Second']);

    // Another device added one before the two had synced.
    final other = file(
      'download-later.sync-conflict-20260101-120000-ABCDEFG.txt',
    )..writeAsStringSync('Second\nThird\n');
    list.reload();
    expect(list.songs, ['that song from the café', 'Second', 'Third']);
    expect(other.existsSync(), false);

    list.remove('Second');
    expect(
      file('download-later.txt').readAsStringSync(),
      'that song from the café\nThird\n',
    );
  });
}
