import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/tags.dart';

void main() {
  for (final name in [
    'v23_art.mp3', 'v24.mp3', 'a.flac', 'a.m4a', 'a.opus', 'a.ogg', 'a.wav', //
  ]) {
    test('reads $name', () {
      final t = readTags(File('test/fixtures/$name'));
      expect(t.title, 'Café del Mar');
      expect(t.artist, 'Björk');
      expect(t.album, '日本 Album');
      expect(t.track, 3);
      if (name != 'a.wav') expect(t.disc, 2); // WAV has no disc field.
      expect(t.durationMs, closeTo(2000, 100));
    });
  }

  test('falls back to ID3v1', () {
    final dir = Directory.systemTemp.createTempSync('v1');
    addTearDown(() => dir.deleteSync(recursive: true));
    List<int> pad(String s, int n) => [
      ...latin1.encode(s),
      ...List.filled(n - s.length, 0),
    ];
    final file = File('${dir.path}/x.mp3')
      ..writeAsBytesSync([
        ...File('test/fixtures/untagged_cbr.mp3').readAsBytesSync(),
        ...pad('TAG', 3),
        ...pad('Café', 30),
        ...pad('Björk', 30),
        ...pad('Live', 30),
        ...pad('1999', 4),
        ...pad('', 28),
        0, 7, 0, // Track 7.
      ]);
    final t = readTags(file);
    expect((t.title, t.artist, t.album, t.track), ('Café', 'Björk', 'Live', 7));
  });

  test('estimates duration without tags or a Xing header', () {
    final t = readTags(File('test/fixtures/untagged_cbr.mp3'));
    expect(t.title, '');
    expect(t.durationMs, closeTo(2000, 100));
  });

  test('never throws on damaged files', () {
    final dir = Directory.systemTemp.createTempSync('tags');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final f in Directory('test/fixtures').listSync().whereType<File>()) {
      final bytes = f.readAsBytesSync();
      final ext = f.path.split('.').last;
      for (var cut = 0; cut < 2000 && cut < bytes.length; cut += 37) {
        final broken = File('${dir.path}/x.$ext')
          ..writeAsBytesSync(bytes.sublist(0, cut));
        readTags(broken);
        final noisy = [...bytes];
        for (var i = cut; i < cut + 8 && i < noisy.length; i++) {
          noisy[i] = 0xff;
        }
        broken.writeAsBytesSync(noisy);
        readTags(broken);
      }
    }
  });
}
