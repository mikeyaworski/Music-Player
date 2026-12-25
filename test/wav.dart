import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Writes a mono WAV: for each part its seconds and how loud a tone, 0 to 1.
void writeWav(
  File file,
  List<(double seconds, double level)> parts, {
  int rate = 44100,
}) {
  final samples = <int>[
    for (final (seconds, level) in parts)
      for (var i = 0; i < seconds * rate; i++)
        (sin(i * 2 * pi * 440 / rate) * level * 32767).round(),
  ];
  final head = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      head.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  head.setUint32(4, 36 + samples.length * 2, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  head
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  head.setUint32(40, samples.length * 2, Endian.little);
  file.writeAsBytesSync([
    ...head.buffer.asUint8List(),
    ...Int16List.fromList(samples).buffer.asUint8List(),
  ]);
}
