import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/later.dart';

void main() {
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
