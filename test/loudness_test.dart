@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/engine/mpv_loudness.dart';

import 'wav.dart';

void main() {
  test('gain evens out songs without clipping', () {
    expect(Loudness.gain(-8, 0), -6);
    expect(Loudness.gain(-20, -10), 6);
    expect(Loudness.gain(-20, -2), 2); // Only 2 dB of headroom.
    expect(Loudness.gain(-20, 0), 0);
    expect(Loudness.gain(-70, -70), 0);
  });

  final dll = File('windows/libmpv/0.42.0/libmpv-2.dll').absolute;
  test('measures real files', () async {
    final meter = MpvLoudnessMeter(dll.path);
    addTearDown(meter.dispose);
    String f(String n) => File('test/fixtures/$n').absolute.path;
    for (var i = 0; i < 2; i++) {
      // A mono sine at 1/8 of full scale, so its peak is -18 dB.
      final r = (await meter.measure(f('a.flac')))!;
      expect(r.peakDb, closeTo(-18.1, 0.3));
      expect(r.lufs, closeTo(-21.8, 0.5)); // From ffmpeg's own ebur128.
      expect(await meter.measure('${f('a.flac')}.missing'), isNull);
    }
  }, skip: dll.existsSync() ? false : 'Run "flutter build windows" first');

  test('finds the silence at both ends', () async {
    final dir = Directory.systemTemp.createTempSync('silence');
    final meter = MpvLoudnessMeter(dll.path);
    addTearDown(() {
      meter.dispose();
      dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/a.wav');
    for (final (rate, parts, from, to) in [
      (44100, [(2.5, 0.0), (2.0, 0.3), (1.5, 0.0)], 2500, 4500),
      (48000, [(2.5, 0.0005), (2.0, 0.3), (1.5, 0.0005)], 2500, 4500),
      // Silence in the middle stays.
      (44100, [(1.0, 0.3), (2.0, 0.0), (1.0, 0.3)], 0, 0),
      (44100, [(3.0, 0.0), (1.0, 0.3), (2.0, 0.0), (1.0, 0.3)], 3000, 0),
      (44100, [(1.0, 0.3), (2.0, 0.0), (1.0, 0.3), (2.0, 0.0)], 0, 4000),
      (44100, [(0.3, 0.0), (2.0, 0.3), (0.5, 0.0)], 300, 0),
    ]) {
      writeWav(file, parts, rate: rate);
      final r = (await meter.measure(file.path))!;
      printOnFailure('$parts $r');
      expect(r.soundFromMs, closeTo(from, 30));
      expect(r.soundToMs, closeTo(to, 30));
    }
    writeWav(file, [(3.0, 0.0)]);
    expect((await meter.measure(file.path))!.lufs, lessThan(-60));
  }, skip: dll.existsSync() ? false : 'Run "flutter build windows" first');
}
