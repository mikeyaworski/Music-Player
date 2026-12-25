part of 'tags.dart';

/// Why a file's tags couldn't be changed. The file is then as it was.
class TagWriteException implements Exception {
  final String message;
  const TagWriteException(this.message);
  @override
  String toString() => message;
}

const _damaged = TagWriteException('This file is damaged or unusual.');

/// Changes the title, artist or album in [file]; [edits] has only the ones to
/// change, and an empty text removes one. Everything else in the file stays,
/// and the audio isn't encoded again.
///
/// A new file is written next to it, read back and only then put in its place,
/// so nothing that goes wrong can damage the song.
void writeTags(File file, Map<String, String> edits) {
  edits = {for (final e in edits.entries) e.key: e.value.trim()};
  if (edits.isEmpty) return;
  final before = readTags(file), modified = file.lastModifiedSync();
  final tmp = temporaryFor(file);
  final ext = file.path.split('.').last.toLowerCase();
  try {
    final f = file.openSync();
    try {
      final r = _Reader(f);
      final List<Object> parts;
      try {
        parts = _withTags(r, ext, edits);
      } on RangeError {
        throw _damaged;
      }
      _writeParts(r, parts, tmp);
    } finally {
      f.closeSync();
    }
    final after = readTags(tmp, ext: ext);
    if ((edits['title'] ?? before.title) != after.title ||
        (edits['artist'] ?? before.artist) != after.artist ||
        (edits['album'] ?? before.album) != after.album ||
        before.track != after.track ||
        (before.durationMs - after.durationMs).abs() > 100) {
      throw _damaged;
    }
    try {
      // Barely newer: enough to be noticed as changed, without making an old
      // song one of the newest.
      tmp.setLastModifiedSync(modified.add(const Duration(seconds: 2)));
    } on FileSystemException {
      // Not possible everywhere; then it counts as changed now.
    }
    replaceFile(tmp, file);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
}

/// The new file: bytes, and (from, to) for a stretch of the old one.
List<Object> _withTags(_Reader r, String ext, Map<String, String> edits) {
  final start = _id3v2(r, 0, Tags());
  final magic = r.at(start, 12);
  final flac = _is(magic, 0, 'fLaC'), ogg = _is(magic, 0, 'OggS');
  final wav = _is(magic, 0, 'RIFF') && _is(magic, 8, 'WAVE');
  if (start > 0 && (flac || ogg || wav)) throw _damaged;
  if (flac) return _flacWith(r, edits);
  if (ogg) return _oggWith(r, edits);
  if (wav) return _wavWith(r, edits);
  if (_is(magic, 4, 'ftyp')) return _mp4With(r, edits);
  if (ext == 'mp3' || ext == 'aac') return _mp3With(r, start, edits);
  throw _damaged;
}

void _writeParts(_Reader r, List<Object> parts, File to) {
  final out = to.openSync(mode: FileMode.writeOnly);
  try {
    for (final p in parts) {
      switch (p) {
        case final Uint8List bytes:
          out.writeFromSync(bytes);
        case (int from, final int end):
          while (from < end) {
            final b = r.at(from, min(1 << 20, end - from));
            if (b.isEmpty) throw _damaged;
            out.writeFromSync(b);
            from += b.length;
          }
      }
    }
    out.flushSync();
  } finally {
    out.closeSync();
  }
}

Uint8List _beBytes(int v, int n) =>
    Uint8List.fromList([for (var i = n - 1; i >= 0; i--) v >> 8 * i & 0xff]);
Uint8List _leBytes(int v, int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) v >> 8 * i & 0xff]);
Uint8List _safeBytes(int v) =>
    Uint8List.fromList([for (var i = 3; i >= 0; i--) v >> 7 * i & 0x7f]);
Uint8List _join(Iterable<List<int>> parts) {
  final out = BytesBuilder(copy: false);
  parts.forEach(out.add);
  return out.takeBytes();
}

/// The names in [fields] that [edits] replaces. Without an artist, the album's
/// artist would be shown instead, so removing the one removes the other.
Set<String> _replaced(Map<String, String> fields, Map<String, String> edits) {
  return {
    for (final MapEntry(:key, :value) in fields.entries)
      if (edits.containsKey(value) ||
          value == 'albumartist' && edits['artist'] == '')
        key,
  };
}

// ---------------------------------------------------------------- ID3 (MP3)

List<Object> _mp3With(_Reader r, int start, Map<String, String> edits) {
  final parts = <Object>[_id3With(r, 0, edits)];
  // The old kind of tag, at the end. It has room for 30 characters each.
  final v1 = r.at(r.length - 128, 128);
  if (r.length - start < 128 || !_is(v1, 0, 'TAG')) {
    return parts..add((start, r.length));
  }
  final places = {'title': 3, 'artist': 33, 'album': 63};
  edits.forEach((field, text) {
    final at = places[field]!, units = text.codeUnits;
    for (var i = 0; i < 30; i++) {
      final c = i < units.length ? units[i] : 0;
      v1[at + i] = c > 255 ? 0x3f : c;
    }
  });
  return parts..addAll([(start, r.length - 128), v1]);
}

/// The ID3v2 tag at [offset], or a new one, with [edits] made.
Uint8List _id3With(_Reader r, int offset, Map<String, String> edits) {
  final h = r.at(offset, 10);
  final old = h.length == 10 && _is(h, 0, 'ID3');
  final version = old ? h[3] : 3, flags = old ? h[5] : 0;
  if (version < 2 || version > 4) throw _damaged;
  if (version == 2 && flags & 0x40 != 0) throw _damaged; // Compressed.
  final drop = _replaced(_id3Fields, edits);
  final frames = <List<int>>[];

  if (old) {
    final size = _syncsafe(h, 6);
    if (size > _maxBlock) throw _damaged;
    var body = r.at(offset + 10, size);
    if (body.length < size) throw _damaged;
    if (version < 4 && flags & 0x80 != 0) body = _resync(body);
    Uint8List get(int at, int n) => Uint8List.sublistView(
      body,
      min(at, body.length),
      min(at + n, body.length),
    );
    var pos = 0;
    if (flags & 0x40 != 0) {
      pos = version == 4 ? _syncsafe(body, 0) : _be(body, 0, 4) + 4;
    }
    final idLen = version == 2 ? 3 : 4, headLen = version == 2 ? 6 : 10;
    while (pos + headLen < body.length && body[pos] != 0) {
      final id = latin1.decode(get(pos, idLen));
      if (!RegExp(r'^[A-Z0-9]+$').hasMatch(id)) throw _damaged;
      var len = version == 2 ? _be(body, pos + 3, 3) : _be(body, pos + 4, 4);
      if (version == 4) {
        final safe = _syncsafe(body, pos + 4);
        if (_frameFollows(get, pos + 10 + safe, body.length) ||
            !_frameFollows(get, pos + 10 + len, body.length)) {
          len = safe;
        }
      }
      final end = pos + headLen + len;
      if (end > body.length) throw _damaged;
      if (!drop.contains(id)) frames.add(body.sublist(pos, end));
      pos = end;
    }
  }

  const ids = {
    'title': ('TT2', 'TIT2'), 'artist': ('TP1', 'TPE1'), //
    'album': ('TAL', 'TALB'),
  };
  edits.forEach((field, text) {
    if (text.isEmpty) return;
    final data = version == 4
        ? [3, ...utf8.encode(text)]
        : [
            1, 0xff, 0xfe, //
            for (final u in text.codeUnits) ...[u & 0xff, u >> 8],
          ];
    final (short, long) = ids[field]!;
    frames.add(
      _join([
        latin1.encode(version == 2 ? short : long),
        switch (version) {
          2 => _beBytes(data.length, 3),
          3 => _beBytes(data.length, 4),
          _ => _safeBytes(data.length),
        },
        if (version > 2) [0, 0],
        data,
      ]),
    );
  });
  final body = _join([...frames, Uint8List(1024)]); // With some room to grow.
  if (body.length >= 1 << 28) throw _damaged;
  return _join([
    latin1.encode('ID3'),
    // Text in UTF-8 is the same with and without unsynchronisation.
    [version, 0, version == 4 ? flags & 0x80 : 0],
    _safeBytes(body.length),
    body,
  ]);
}

// ------------------------------------------------- Vorbis comments, FLAC, Ogg

/// The comment block in [b], whose text starts at [pos], with [edits] made.
Uint8List _vorbisWith(Uint8List b, int pos, Map<String, String> edits) {
  final drop = _replaced(_vorbisFields, edits);
  final vendorEnd = pos + 4 + _le(b, pos, 4);
  final count = _le(b, vendorEnd, 4);
  final kept = <Uint8List>[];
  var at = vendorEnd + 4;
  for (var i = 0; i < count; i++) {
    final end = at + 4 + _le(b, at, 4);
    if (end > b.length) throw _damaged;
    final eq = b.indexOf(0x3d, at + 4);
    final name = eq < 0 || eq >= end
        ? ''
        : latin1.decode(b.sublist(at + 4, eq)).toUpperCase();
    if (!drop.contains(name)) kept.add(b.sublist(at, end));
    at = end;
  }
  edits.forEach((field, text) {
    if (text.isEmpty) return;
    final c = utf8.encode('${field.toUpperCase()}=$text');
    kept.add(_join([_leBytes(c.length, 4), c]));
  });
  return _join([
    b.sublist(0, vendorEnd),
    _leBytes(kept.length, 4),
    ...kept,
    b.sublist(at),
  ]);
}

List<Object> _flacWith(_Reader r, Map<String, String> edits) {
  final blocks = <(int, Object)>[]; // Type, and bytes or a stretch.
  var pos = 4, last = false, done = false;
  while (!last) {
    final h = r.at(pos, 4);
    if (h.length < 4) throw _damaged;
    final type = h[0] & 0x7f, body = pos + 4, end = body + _be(h, 1, 3);
    last = h[0] & 0x80 != 0;
    if (end > r.length) throw _damaged;
    if (type != 4) {
      blocks.add((type, (body, end)));
    } else if (!done) {
      blocks.add((4, _vorbisWith(r.at(body, end - body), 0, edits)));
      done = true;
    }
    pos = end;
  }
  if (!done) blocks.insert(1, (4, _vorbisWith(Uint8List(8), 0, edits)));
  final parts = <Object>[latin1.encode('fLaC')];
  for (final (i, (type, data)) in blocks.indexed) {
    final length = switch (data) {
      final Uint8List b => b.length,
      (final int from, final int to) => to - from,
      _ => throw _damaged,
    };
    if (length >= 1 << 24) throw _damaged;
    parts.addAll([
      _join([
        [type | (i == blocks.length - 1 ? 0x80 : 0)],
        _beBytes(length, 3),
      ]),
      data,
    ]);
  }
  return parts..add((pos, r.length));
}

final _oggCrc = [
  for (var i = 0; i < 256; i++)
    () {
      var c = i << 24;
      for (var k = 0; k < 8; k++) {
        c = (c << 1 ^ (c & 0x80000000 != 0 ? 0x04c11db7 : 0)) & 0xffffffff;
      }
      return c;
    }(),
];

void _signOggPage(Uint8List page) {
  page.fillRange(22, 26, 0);
  var c = 0;
  for (final b in page) {
    c = (c << 8 ^ _oggCrc[c >> 24 ^ b]) & 0xffffffff;
  }
  page.setAll(22, _leBytes(c, 4));
}

List<Object> _oggWith(_Reader r, Map<String, String> edits) {
  var pos = 0;
  Uint8List? page() {
    final h = r.at(pos, 27);
    if (h.isEmpty) return null;
    if (h.length < 27 || !_is(h, 0, 'OggS')) throw _damaged;
    final lacing = r.at(pos + 27, h[26]);
    final size = 27 + h[26] + lacing.fold<int>(0, (a, b) => a + b);
    final b = r.at(pos, size);
    if (b.length < size) throw _damaged;
    pos += size;
    return b;
  }

  // The stream header has a page to itself. Then come the comments and, in
  // Vorbis, a setup packet; the audio starts on a page of its own again.
  final first = page()!, serial = _le(first, 14, 4);
  final opus = _is(first, 27 + first[26], 'OpusHead');
  final packets = <Uint8List>[];
  var packet = BytesBuilder(), oldPages = 0;
  while (packets.length < (opus ? 1 : 2)) {
    final b = page();
    if (b == null || _le(b, 14, 4) != serial) throw _damaged;
    oldPages++;
    var at = 27 + b[26];
    for (var i = 0; i < b[26]; i++) {
      final n = b[27 + i];
      packet.add(b.sublist(at, at + n));
      at += n;
      if (n < 255) {
        packets.add(packet.takeBytes());
        packet = BytesBuilder();
      }
    }
  }
  if (packet.isNotEmpty || packets.length != (opus ? 1 : 2)) throw _damaged;
  final head = opus ? 'OpusTags' : '\u0003vorbis';
  if (!_is(packets[0], 0, head)) throw _damaged;
  packets[0] = _vorbisWith(packets[0], head.length, edits);

  final lacing = [
    for (final p in packets) ...[
      ...List.filled(p.length ~/ 255, 255),
      p.length % 255,
    ],
  ];
  final data = _join(packets);
  final parts = <Object>[first];
  var from = 0, newPages = 0;
  for (var i = 0; i < lacing.length; i += 255) {
    final part = lacing.sublist(i, min(i + 255, lacing.length));
    final to = from + part.fold<int>(0, (a, b) => a + b);
    final b = _join([
      latin1.encode('OggS'),
      [0, i > 0 && lacing[i - 1] == 255 ? 1 : 0],
      // The position is 0, or -1 if no packet ends here.
      List.filled(8, part.any((n) => n < 255) ? 0 : 0xff),
      _leBytes(serial, 4),
      _leBytes(++newPages, 4),
      [0, 0, 0, 0, part.length],
      part,
      data.sublist(from, to),
    ]);
    _signOggPage(b);
    parts.add(b);
    from = to;
  }
  if (newPages == oldPages) return parts..add((pos, r.length));
  // The pages are numbered, so the rest has to move up.
  while (true) {
    final b = page();
    if (b == null) return parts;
    if (_le(b, 14, 4) == serial) {
      b.setAll(18, _leBytes(_le(b, 18, 4) + newPages - oldPages, 4));
      _signOggPage(b);
    }
    parts.add(b);
  }
}

// ----------------------------------------------------------------------- WAV

List<Object> _wavWith(_Reader r, Map<String, String> edits) {
  const ids = {'title': 'INAM', 'artist': 'IART', 'album': 'IPRD'};
  Uint8List chunk(String id, List<int> data) => _join([
    latin1.encode(id),
    _leBytes(data.length, 4),
    data,
    if (data.length.isOdd) [0],
  ]);
  Uint8List info(Uint8List old) {
    final drop = {for (final f in edits.keys) ids[f]};
    final kept = <Uint8List>[];
    for (var i = 4; i + 8 <= old.length;) {
      final n = _le(old, i + 4, 4), end = i + 8 + n;
      if (end > old.length) throw _damaged;
      final id = latin1.decode(old.sublist(i, i + 4));
      if (!drop.contains(id)) kept.add(chunk(id, old.sublist(i + 8, end)));
      i = end + (n & 1);
    }
    return chunk(
      'LIST',
      _join([
        latin1.encode('INFO'),
        ...kept,
        for (final MapEntry(key: field, value: text) in edits.entries)
          if (text.isNotEmpty) chunk(ids[field]!, [...utf8.encode(text), 0]),
      ]),
    );
  }

  final parts = <Object>[];
  var pos = 12, size = 4, done = false;
  void add(Object part, int length) {
    parts.add(part);
    size += length;
  }

  while (pos + 8 <= r.length) {
    final h = r.at(pos, 8), len = _le(h, 4, 4), body = pos + 8;
    final end = min(body + len + (len & 1), r.length);
    Uint8List? changed;
    if (_is(h, 0, 'id3 ') || _is(h, 0, 'ID3 ')) {
      changed = chunk('id3 ', _id3With(r, body, edits));
    } else if (_is(h, 0, 'LIST') && _is(r.at(body, 4), 0, 'INFO')) {
      if (len > _maxText) throw _damaged;
      changed = info(r.at(body, len));
    }
    if (changed != null) {
      add(changed, changed.length);
      done = true;
    } else {
      add((pos, end), end - pos);
    }
    pos = end;
  }
  if (!done) {
    if (size.isOdd) add(Uint8List(1), 1);
    final added = info(Uint8List(0));
    add(added, added.length);
  }
  if (size > 0xffffffff) throw _damaged;
  return [
    _join([latin1.encode('RIFF'), _leBytes(size, 4), latin1.encode('WAVE')]),
    ...parts,
  ];
}

// ----------------------------------------------------------------- MP4 / M4A

typedef _Box = ({String type, int start, int body, int end});

List<_Box> _boxes(Uint8List b, int from, int to) {
  final boxes = <_Box>[];
  while (from + 8 <= to) {
    final size = _be(b, from, 4), end = from + size;
    if (size < 8 || end > to) throw _damaged;
    final type = latin1.decode(b.sublist(from + 4, from + 8));
    boxes.add((type: type, start: from, body: from + 8, end: end));
    from = end;
  }
  return boxes;
}

Uint8List _box(String type, List<List<int>> content) {
  final data = _join(content);
  return _join([_beBytes(data.length + 8, 4), latin1.encode(type), data]);
}

/// [b] from [from] to [to], with [change] made to its first box of [type], or
/// a new one added at the end. [change] gets null then.
List<Uint8List> _within(
  Uint8List b,
  int from,
  int to,
  String type,
  Uint8List Function(_Box? box) change,
) {
  final box = _boxes(b, from, to).where((x) => x.type == type).firstOrNull;
  return [
    b.sublist(from, box?.start ?? to),
    change(box),
    if (box != null) b.sublist(box.end, to),
  ];
}

List<Object> _mp4With(_Reader r, Map<String, String> edits) {
  var pos = 0, moovAt = -1, moovEnd = -1;
  while (pos + 8 <= r.length) {
    final h = r.at(pos, 16);
    var size = _be(h, 0, 4);
    if (size == 1 && h.length == 16) size = _be(h, 8, 8);
    if (size == 0) size = r.length - pos;
    if (size < 8 || pos + size > r.length) throw _damaged;
    if (_is(h, 4, 'moov')) {
      if (moovAt >= 0 || _be(h, 0, 4) < 8) throw _damaged;
      (moovAt, moovEnd) = (pos, pos + size);
    } else if (_is(h, 4, 'moof')) {
      throw const TagWriteException(
        'This kind of M4A, made for streaming, can\'t be edited.',
      );
    }
    pos += size;
  }
  if (moovAt < 0 || moovEnd - moovAt > _maxBlock) throw _damaged;
  final b = r.at(moovAt, moovEnd - moovAt);

  final drop = _replaced(_mp4Fields, edits);
  final names = {
    for (final MapEntry(:key, :value) in _mp4Fields.entries) value: key,
  };
  Uint8List ilst(_Box? old) => _box('ilst', [
    if (old != null)
      for (final x in _boxes(b, old.body, old.end))
        if (!drop.contains(x.type)) b.sublist(x.start, x.end),
    for (final MapEntry(key: field, value: text) in edits.entries)
      if (text.isNotEmpty)
        _box(names[field]!, [
          _box('data', [
            [0, 0, 0, 1, 0, 0, 0, 0], // 1 stands for UTF-8.
            utf8.encode(text),
          ]),
        ]),
  ]);
  Uint8List meta(_Box? old) {
    if (old == null) {
      return _box('meta', [
        Uint8List(4),
        _box('hdlr', [
          Uint8List(8),
          latin1.encode('mdirappl'),
          Uint8List(9), //
        ]),
        ilst(null),
      ]);
    }
    // Usually has a 4-byte version field; QuickTime files leave it out.
    final from = old.body + (_is(b, old.body + 4, 'hdlr') ? 0 : 4);
    return _box('meta', [
      b.sublist(old.body, from),
      ..._within(b, from, old.end, 'ilst', ilst),
    ]);
  }

  final moov = _box(
    'moov',
    _within(b, 8, b.length, 'udta', (old) {
      if (old == null) return _box('udta', [meta(null)]);
      // Some end with four zeros, which are not a box.
      final tail = _boxesEnd(b, old.body, old.end);
      return _box('udta', [..._within(b, old.body, tail, 'meta', meta)]);
    }),
  );
  _moveChunks(moov, 8, moov.length, moovEnd, moov.length - b.length);
  return [(0, moovAt), moov, (moovEnd, r.length)];
}

int _boxesEnd(Uint8List b, int from, int to) =>
    to - from >= 4 && (_boxesFit(b, from, to - 4)) ? to - 4 : to;

/// True if boxes fill the stretch up to four zeros that end it.
bool _boxesFit(Uint8List b, int from, int to) {
  while (from < to) {
    if (from + 8 > to) return false;
    final size = _be(b, from, 4);
    if (size < 8) return false;
    from += size;
  }
  return from == to && _be(b, to, 4) == 0;
}

/// The index says where in the file each piece of audio is. Those after
/// [after] have moved by [by].
void _moveChunks(Uint8List b, int from, int to, int after, int by) {
  for (final x in _boxes(b, from, to)) {
    if (const {'trak', 'mdia', 'minf', 'stbl'}.contains(x.type)) {
      _moveChunks(b, x.body, x.end, after, by);
    } else if (x.type == 'stco' || x.type == 'co64') {
      final n = x.type == 'stco' ? 4 : 8, count = _be(b, x.body + 4, 4);
      if (x.body + 8 + count * n > x.end) throw _damaged;
      for (var i = 0; i < count; i++) {
        final at = x.body + 8 + i * n, offset = _be(b, at, n);
        if (offset < after) continue;
        if (n == 4 && offset + by > 0xffffffff) throw _damaged;
        b.setAll(at, _beBytes(offset + by, n));
      }
    }
  }
}
