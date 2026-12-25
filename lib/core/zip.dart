import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Just enough of the ZIP format for backups: small files, no encryption.

final _crcTable = List<int>.generate(256, (n) {
  for (var k = 0; k < 8; k++) {
    n = n.isOdd ? 0xEDB88320 ^ (n >>> 1) : n >>> 1;
  }
  return n;
});

int crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return c ^ 0xFFFFFFFF;
}

Uint8List writeZip(Map<String, List<int>> files) {
  final now = DateTime.now();
  final time = now.hour << 11 | now.minute << 5 | now.second ~/ 2;
  final date = (now.year - 1980) << 9 | now.month << 5 | now.day;
  final out = BytesBuilder(), directory = BytesBuilder();
  files.forEach((path, data) {
    final name = utf8.encode(path);
    final packed = ZLibCodec(raw: true).encode(data);
    final offset = out.length;
    // The part that the local header and the directory have in common.
    final common = _bytes([
      (20, 2), (0x0800, 2), (8, 2), // Version; UTF-8 names; deflate.
      (time, 2), (date, 2), (crc32(data), 4),
      (packed.length, 4), (data.length, 4), (name.length, 2), (0, 2),
    ]);
    out
      ..add(_bytes([(0x04034b50, 4)]))
      ..add(common)
      ..add(name)
      ..add(packed);
    directory
      ..add(_bytes([(0x02014b50, 4), (20, 2)]))
      ..add(common)
      ..add(_bytes([(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)]))
      ..add(name);
  });
  final start = out.length, size = directory.length;
  out
    ..add(directory.takeBytes())
    ..add(
      _bytes([
        (0x06054b50, 4), (0, 2), (0, 2), //
        (files.length, 2), (files.length, 2), (size, 4), (start, 4), (0, 2),
      ]),
    );
  return out.takeBytes();
}

Uint8List _bytes(List<(int value, int size)> fields) => Uint8List.fromList([
  for (final (value, size) in fields)
    for (var i = 0; i < size; i++) value >>> (8 * i) & 0xFF,
]);

/// The files in a ZIP. Throws a [FormatException] if it is damaged, isn't a
/// ZIP, or unpacks to more than [limit] bytes.
Map<String, Uint8List> readZip(Uint8List zip, {int limit = 64 << 20}) {
  try {
    return _read(ByteData.sublistView(zip), zip, limit);
  } on RangeError {
    throw const FormatException('Damaged ZIP');
  }
}

Map<String, Uint8List> _read(ByteData d, Uint8List zip, int limit) {
  int u16(int at) => d.getUint16(at, Endian.little);
  int u32(int at) => d.getUint32(at, Endian.little);

  // The end record is last, but a comment of up to 64 KB may follow it.
  var end = zip.length - 22;
  while (end >= 0 && u32(end) != 0x06054b50) {
    end--;
  }
  if (end < 0) throw const FormatException('Not a ZIP');

  final files = <String, Uint8List>{};
  var at = u32(end + 16), left = limit;
  for (var n = u16(end + 10); n > 0; n--) {
    if (u32(at) != 0x02014b50) throw const FormatException('Damaged ZIP');
    final flags = u16(at + 8), method = u16(at + 10);
    final crc = u32(at + 16), size = u32(at + 20);
    final nameEnd = at + 46 + u16(at + 28);
    final rawName = Uint8List.sublistView(zip, at + 46, nameEnd);
    final name = utf8
        .decode(rawName, allowMalformed: true)
        .replaceAll('\\', '/');
    final local = u32(at + 42);
    at = nameEnd + u16(at + 30) + u16(at + 32);
    if (name.endsWith('/')) continue; // A folder.
    if (flags.isOdd) throw const FormatException('Encrypted ZIP');

    final start = local + 30 + u16(local + 26) + u16(local + 28);
    final packed = Uint8List.sublistView(zip, start, start + size);
    final sink = _LimitedSink(left);
    if (method == 0) {
      sink.add(packed);
    } else if (method == 8) {
      ZLibDecoder(raw: true).startChunkedConversion(sink)
        ..add(packed)
        ..close();
    } else {
      throw const FormatException('Unknown compression');
    }
    final data = sink.bytes.takeBytes();
    if (crc32(data) != crc) throw const FormatException('Damaged ZIP');
    left -= data.length;
    files[name] = data;
  }
  return files;
}

class _LimitedSink extends ByteConversionSink {
  final int limit;
  final bytes = BytesBuilder();
  _LimitedSink(this.limit);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) {
      throw const FormatException('Too big');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
