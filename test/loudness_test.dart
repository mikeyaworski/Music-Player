@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/engine/mpv_loudness.dart';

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
}
