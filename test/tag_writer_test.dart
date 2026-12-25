import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/tags.dart';

int be(List<int> b, int at) =>
    b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];

/// The start of every chunk of audio that an M4A's index points to.
List<List<int>> chunks(Uint8List b) {
  final at = latin1.decode(b).indexOf('stco');
  return [
    for (var i = 0; i < be(b, at + 8); i++)
      b.sublist(be(b, at + 12 + i * 4)).take(32).toList(),
  ];
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('write'));
  tearDown(() => dir.deleteSync(recursive: true));
  File copy(String name) =>
      File('test/fixtures/$name').copySync('${dir.path}/$name');

  for (final name in [
    'v23_art.mp3', 'v24.mp3', 'untagged_cbr.mp3', 'a.flac', 'a.m4a', //
    'a.opus', 'a.ogg', 'a.wav',
  ]) {
    test('edits $name', () {
      final file = copy(name), old = readTags(file);
      final date = file.lastModifiedSync();
      void check(String title, String artist, String album) {
        final t = readTags(file);
        expect((t.title, t.artist, t.album), (title, artist, album));
        expect((t.track, t.disc), (old.track, old.disc));
        expect(t.durationMs, closeTo(old.durationMs, 60));
        expect(dir.listSync(), hasLength(1)); // Nothing left behind.
      }

      writeTags(file, {'title': ' Ünïcode – 日本 🎵 '});
      check('Ünïcode – 日本 🎵', old.artist, old.album);
      expect(file.lastModifiedSync().difference(date).inSeconds, 2);
      writeTags(file, {'title': 'x', 'artist': 'A & B; C', 'album': 'New'});
      check('x', 'A & B; C', 'New');
      final long = 'long ' * 14000; // More than a page of Ogg.
      writeTags(file, {'album': long});
      check('x', 'A & B; C', long.trim());
      writeTags(file, {'album': 'Short', 'title': '', 'artist': ''});
      check('', '', 'Short');
      writeTags(file, {'title': 'Back', 'artist': 'Again'});
      check('Back', 'Again', 'Short');
    });
  }

  test('an M4A\'s index still points to its audio', () {
    final file = copy('a.m4a'), before = chunks(file.readAsBytesSync());
    expect(before, isNotEmpty);
    for (final title in ['A much longer title than it had before', 'x']) {
      writeTags(file, {'title': title});
      expect(chunks(file.readAsBytesSync()), before);
    }
  });

  test('keeps pictures and other tags', () {
    final file = copy('v23_art.mp3');
    int find(String s) => latin1.decode(file.readAsBytesSync()).indexOf(s);
    expect(find('APIC'), greaterThan(0));
    writeTags(file, {'title': 'New'});
    expect(find('APIC'), greaterThan(0));
  });

  test('edits old kinds of MP3 tag', () {
    final audio = File('test/fixtures/untagged_cbr.mp3').readAsBytesSync();
    final v1 = [
      ...latin1.encode('TAG'), ...latin1.encode('Old title'.padRight(30)), //
      ...List.filled(95, 0),
    ];
    List<int> v22(String id, String text) => [
      ...latin1.encode(id), 0, 0, text.length + 1, 0, ...latin1.encode(text), //
    ];
    final frames = [...v22('TT2', 'Old'), ...v22('TP1', 'Someone')];
    final file = File('${dir.path}/old.mp3')
      ..writeAsBytesSync([
        ...latin1.encode('ID3'), 2, 0, 0, 0, 0, 0, frames.length, //
        ...frames, ...audio, ...v1,
      ]);
    writeTags(file, {'title': 'Größe 日本'});
    var t = readTags(file);
    expect((t.title, t.artist), ('Größe 日本', 'Someone'));
    writeTags(file, {'title': ''});
    t = readTags(file);
    expect((t.title, t.artist), ('', 'Someone'));
    expect(latin1.decode(file.readAsBytesSync()), isNot(contains('Old title')));
  });

  test('leaves a file alone that it can\'t edit safely', () {
    for (final f in Directory('test/fixtures').listSync().whereType<File>()) {
      final bytes = f.readAsBytesSync(), ext = f.path.split('.').last;
      final file = File('${dir.path}/x.$ext');
      for (var cut = 0; cut < 2000 && cut < bytes.length; cut += 61) {
        final noisy = Uint8List.fromList(bytes);
        for (var i = cut; i < cut + 8 && i < noisy.length; i++) {
          noisy[i] = 0xff;
        }
        for (final broken in [bytes.sublist(0, cut), noisy]) {
          file.writeAsBytesSync(broken);
          try {
            writeTags(file, {'title': 'New'});
            expect(readTags(file).title, 'New');
          } on TagWriteException {
            expect(file.readAsBytesSync(), broken);
          }
          expect(dir.listSync(), hasLength(1));
        }
      }
      file.deleteSync();
    }
  });
}
