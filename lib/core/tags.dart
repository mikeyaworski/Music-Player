import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'files.dart';

part 'tag_writer.dart';

/// Text tags and duration read from an audio file. Artwork is skipped.
class Tags {
  String title = '', artist = '', album = '', albumArtist = '';
  int track = 0, disc = 0, durationMs = 0;

  /// Sets a field only if no earlier (better) source has filled it.
  void put(String field, String value) {
    value = value.replaceAll('\u0000', '').trim();
    if (value.isEmpty) return;
    switch (field) {
      case 'title':
        if (title.isEmpty) title = value;
      case 'artist':
        if (artist.isEmpty) artist = value;
      case 'album':
        if (album.isEmpty) album = value;
      case 'albumartist':
        if (albumArtist.isEmpty) albumArtist = value;
      case 'track':
        if (track == 0) track = _leadingInt(value);
      case 'disc':
        if (disc == 0) disc = _leadingInt(value);
    }
  }
}

const audioExtensions = {
  'mp3', 'm4a', 'm4b', 'aac', 'flac', 'ogg', 'oga', 'opus', 'wav', //
};

const _maxText = 1 << 20;
const _maxBlock = 32 << 20;

int _leadingInt(String s) =>
    int.tryParse(RegExp(r'^\s*(\d{1,6})').firstMatch(s)?.group(1) ?? '') ?? 0;

/// Reads tags from [file]. Damaged files give whatever could be read. [ext] is
/// for a file whose name doesn't end in its kind.
Tags readTags(File file, {String? ext}) {
  final tags = Tags();
  final f = file.openSync();
  try {
    final r = _Reader(f);
    ext ??= file.path.split('.').last.toLowerCase();
    final start = _id3v2(r, 0, tags);
    final magic = r.at(start, 12);
    if (_is(magic, 0, 'fLaC')) {
      _flac(r, start + 4, tags);
    } else if (_is(magic, 0, 'OggS')) {
      _ogg(r, start, tags);
    } else if (_is(magic, 0, 'RIFF') && _is(magic, 8, 'WAVE')) {
      _wav(r, start + 12, tags);
    } else if (_is(magic, 4, 'ftyp')) {
      _mp4(r, 0, r.length, tags, 0);
    } else if (ext == 'mp3') {
      _mp3Duration(r, start, tags);
      _id3v1(r, tags);
    }
  } on FileSystemException {
    rethrow;
  } catch (_) {
    // Malformed tag data: keep what was read before the bad part.
  } finally {
    f.closeSync();
  }
  if (tags.artist.isEmpty) tags.artist = tags.albumArtist;
  return tags;
}

class _Reader {
  final RandomAccessFile f;
  final int length;
  _Reader(this.f) : length = f.lengthSync();

  /// Up to [count] bytes at [offset]; shorter at the end of the file.
  Uint8List at(int offset, int count) {
    if (offset < 0 || offset >= length || count <= 0) return Uint8List(0);
    f.setPositionSync(offset);
    return f.readSync(min(count, length - offset));
  }
}

bool _is(Uint8List b, int at, String s) {
  if (b.length < at + s.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[at + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

int _be(Uint8List b, int at, int n) {
  var v = 0;
  for (var i = 0; i < n; i++) {
    v = v << 8 | b[at + i];
  }
  return v;
}

int _le(Uint8List b, int at, int n) {
  var v = 0;
  for (var i = n - 1; i >= 0; i--) {
    v = v << 8 | b[at + i];
  }
  return v;
}

int _syncsafe(Uint8List b, int at) =>
    (b[at] & 0x7f) << 21 |
    (b[at + 1] & 0x7f) << 14 |
    (b[at + 2] & 0x7f) << 7 |
    (b[at + 3] & 0x7f);

String _utf8(List<int> b) => utf8.decode(b, allowMalformed: true);

// ---------------------------------------------------------------- ID3 (MP3)

const _id3Fields = {
  'TIT2': 'title',
  'TT2': 'title',
  'TPE1': 'artist',
  'TP1': 'artist',
  'TALB': 'album',
  'TAL': 'album',
  'TPE2': 'albumartist',
  'TP2': 'albumartist',
  'TRCK': 'track',
  'TRK': 'track',
  'TPOS': 'disc',
  'TPA': 'disc',
};

/// Reads an ID3v2 tag at [offset]; returns where the audio starts.
int _id3v2(_Reader r, int offset, Tags tags) {
  final h = r.at(offset, 10);
  if (h.length < 10 || !_is(h, 0, 'ID3')) return offset;
  final version = h[3], flags = h[5], size = _syncsafe(h, 6);
  final end = offset + 10 + size;
  final next = end + (version == 4 && flags & 0x10 != 0 ? 10 : 0);
  if (version < 2 || version > 4) return next;

  // Old-style unsynchronisation covers the whole tag, so decode it first.
  Uint8List? whole;
  if (version < 4 && flags & 0x80 != 0) {
    if (size > _maxBlock) return next;
    whole = _resync(r.at(offset + 10, size));
  }
  Uint8List get(int at, int n) => whole == null
      ? r.at(offset + 10 + at, n)
      : Uint8List.sublistView(
          whole,
          min(at, whole.length),
          min(at + n, whole.length),
        );
  final limit = whole?.length ?? size;

  var pos = 0;
  if (flags & 0x40 != 0 && version > 2) {
    final x = get(0, 4);
    pos = version == 4 ? _syncsafe(x, 0) : _be(x, 0, 4) + 4;
  }
  final idLen = version == 2 ? 3 : 4, headLen = version == 2 ? 6 : 10;
  while (pos + headLen < limit) {
    final fh = get(pos, headLen);
    if (fh.length < headLen || fh[0] == 0) break;
    final id = latin1.decode(fh.sublist(0, idLen));
    if (!RegExp(r'^[A-Z0-9]+$').hasMatch(id)) break;
    var len = version == 2 ? _be(fh, 3, 3) : _be(fh, 4, 4);
    if (version == 4) {
      final safe = _syncsafe(fh, 4);
      // Some taggers write plain sizes in v2.4; trust whichever lines up.
      if (safe != len && _frameFollows(get, pos + 10 + safe, limit)) {
        len = safe;
      } else if (safe != len && !_frameFollows(get, pos + 10 + len, limit)) {
        len = safe;
      }
    }
    pos += headLen;
    final field = _id3Fields[id];
    if (field != null && len > 1 && len <= _maxText) {
      var data = get(pos, len);
      final fmt = version == 4 ? fh[9] : 0;
      final packed = version == 4
          ? fmt & 0x0c != 0
          : version == 3 && fh[9] & 0xc0 != 0;
      if (!packed) {
        if (fmt & 0x01 != 0 && data.length > 4) data = data.sublist(4);
        if (fmt & 0x02 != 0) data = _resync(data);
        tags.put(field, _id3Text(data));
      }
    }
    pos += len;
  }
  return next;
}

bool _frameFollows(Uint8List Function(int, int) get, int at, int limit) {
  if (at == limit) return true;
  if (at > limit) return false;
  final b = get(at, 4);
  if (b.isEmpty || b[0] == 0) return true;
  return b.length == 4 &&
      b.every((c) => c >= 0x30 && c <= 0x39 || c >= 0x41 && c <= 0x5a);
}

Uint8List _resync(Uint8List b) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < b.length; i++) {
    out.addByte(b[i]);
    if (b[i] == 0xff && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return out.takeBytes();
}

String _id3Text(Uint8List b) {
  if (b.isEmpty) return '';
  final d = b.sublist(1);
  final text = switch (b[0]) {
    1 => _utf16(d, true),
    2 => _utf16(d, false),
    3 => _utf8(d),
    _ => latin1.decode(d),
  };
  return text
      .split('\u0000')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join('; ');
}

String _utf16(Uint8List b, bool littleByDefault) {
  var little = littleByDefault;
  final units = <int>[];
  for (var i = 0; i + 1 < b.length; i += 2) {
    final hi = b[i], lo = b[i + 1];
    if (hi == 0xff && lo == 0xfe) {
      little = true;
    } else if (hi == 0xfe && lo == 0xff) {
      little = false;
    } else {
      units.add(little ? lo << 8 | hi : hi << 8 | lo);
    }
  }
  return String.fromCharCodes(units);
}

void _id3v1(_Reader r, Tags tags) {
  final b = r.at(r.length - 128, 128);
  if (b.length < 128 || !_is(b, 0, 'TAG')) return;
  String s(int from, int n) =>
      latin1.decode(b.sublist(from, from + n)).split('\u0000').first;
  tags.put('title', s(3, 30));
  tags.put('artist', s(33, 30));
  tags.put('album', s(63, 30));
  if (b[125] == 0 && b[126] != 0) tags.put('track', '${b[126]}');
}

class _Frame {
  final int size, bitrate, sampleRate, samples, xingOffset;
  _Frame(
    this.size,
    this.bitrate,
    this.sampleRate,
    this.samples,
    this.xingOffset,
  );
}

const _rates1 = [
  [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
  [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
];
const _rates2 = [
  [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
  [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
];

_Frame? _mpegFrame(Uint8List b, int i) {
  if (i + 4 > b.length || b[i] != 0xff || b[i + 1] & 0xe0 != 0xe0) return null;
  final ver = b[i + 1] >> 3 & 3, layerBits = b[i + 1] >> 1 & 3;
  final br = b[i + 2] >> 4, sr = b[i + 2] >> 2 & 3, pad = b[i + 2] >> 1 & 1;
  if (ver == 1 || layerBits == 0 || br == 0 || br == 15 || sr == 3) return null;
  final v1 = ver == 3, layer = 3 - layerBits; // 0 = layer I
  final bitrate = (v1 ? _rates1 : _rates2)[layer][br] * 1000;
  final rate = [44100, 48000, 32000][sr] ~/ (v1 ? 1 : (ver == 2 ? 2 : 4));
  final samples = layer == 0 ? 384 : (layer == 2 && !v1 ? 576 : 1152);
  final size = layer == 0
      ? (12 * bitrate ~/ rate + pad) * 4
      : samples ~/ 8 * bitrate ~/ rate + pad;
  final mono = b[i + 3] >> 6 == 3;
  return _Frame(
    size,
    bitrate,
    rate,
    samples,
    4 + (v1 ? (mono ? 17 : 32) : (mono ? 9 : 17)),
  );
}

void _mp3Duration(_Reader r, int start, Tags tags) {
  final b = r.at(start, 128 * 1024);
  for (var i = 0; i + 4 < b.length; i++) {
    final frame = _mpegFrame(b, i);
    if (frame == null) continue;
    // A real frame is followed by another one; random 0xFF bytes are not.
    if (i + frame.size + 4 < b.length &&
        _mpegFrame(b, i + frame.size) == null) {
      continue;
    }
    int? frames;
    final x = i + frame.xingOffset;
    if ((_is(b, x, 'Xing') || _is(b, x, 'Info')) && x + 12 <= b.length) {
      if (b[x + 7] & 1 != 0) frames = _be(b, x + 8, 4);
    } else if (_is(b, i + 36, 'VBRI') && i + 54 <= b.length) {
      frames = _be(b, i + 50, 4);
    }
    tags.durationMs = frames != null && frames > 0
        ? frames * frame.samples * 1000 ~/ frame.sampleRate
        : (r.length - start - i) * 8000 ~/ frame.bitrate;
    return;
  }
}

// ------------------------------------------------- Vorbis comments, FLAC, Ogg

const _vorbisFields = {
  'TITLE': 'title',
  'ARTIST': 'artist',
  'ALBUM': 'album',
  'ALBUMARTIST': 'albumartist',
  'ALBUM ARTIST': 'albumartist',
  'TRACKNUMBER': 'track',
  'DISCNUMBER': 'disc',
};

void _vorbisComment(Uint8List b, int pos, Tags tags) {
  pos += 4 + _le(b, pos, 4);
  final count = _le(b, pos, 4);
  pos += 4;
  final values = <String, List<String>>{};
  for (var i = 0; i < count && pos + 4 <= b.length; i++) {
    final len = _le(b, pos, 4);
    pos += 4;
    if (pos + len > b.length) break;
    if (len <= _maxText) {
      final eq = b.indexOf(0x3d, pos);
      if (eq > pos && eq < pos + len) {
        final field =
            _vorbisFields[latin1.decode(b.sublist(pos, eq)).toUpperCase()];
        if (field != null) {
          (values[field] ??= []).add(_utf8(b.sublist(eq + 1, pos + len)));
        }
      }
    }
    pos += len;
  }
  values.forEach((field, v) => tags.put(field, v.join('; ')));
}

void _flac(_Reader r, int pos, Tags tags) {
  while (true) {
    final h = r.at(pos, 4);
    if (h.length < 4) return;
    final type = h[0] & 0x7f, len = _be(h, 1, 3);
    if (type == 0) {
      final b = r.at(pos + 4, len);
      final rate = _be(b, 10, 3) >> 4;
      final samples = (b[13] & 0x0f) << 32 | _be(b, 14, 4);
      if (rate > 0) tags.durationMs = samples * 1000 ~/ rate;
    } else if (type == 4) {
      _vorbisComment(r.at(pos + 4, len), 0, tags);
    }
    if (h[0] & 0x80 != 0) return;
    pos += 4 + len;
  }
}

void _ogg(_Reader r, int start, Tags tags) {
  // The first two packets are the stream header and the comments.
  final packets = <Uint8List>[];
  var packet = BytesBuilder();
  var pos = start, read = 0;
  while (packets.length < 2 && read < _maxBlock) {
    final h = r.at(pos, 27);
    if (h.length < 27 || !_is(h, 0, 'OggS')) break;
    final lacing = r.at(pos + 27, h[26]);
    final body = r.at(pos + 27 + h[26], lacing.fold(0, (a, b) => a + b));
    var at = 0;
    for (final n in lacing) {
      packet.add(Uint8List.sublistView(body, at, at + n));
      at += n;
      if (n < 255) {
        packets.add(packet.takeBytes());
        packet = BytesBuilder();
        if (packets.length == 2) break;
      }
    }
    pos += 27 + h[26] + body.length;
    read += body.length;
  }
  if (packets.isEmpty) return;
  final head = packets[0];
  var rate = 0, skip = 0;
  if (_is(head, 0, 'OpusHead')) {
    rate = 48000;
    skip = _le(head, 10, 2);
  } else if (_is(head, 1, 'vorbis')) {
    rate = _le(head, 12, 4);
  }
  // The last page says how many samples the stream holds.
  final tailSize = min(r.length, 128 * 1024);
  final tail = r.at(r.length - tailSize, tailSize);
  for (var i = tail.length - 27; i >= 0 && rate > 0; i--) {
    if (tail[i] == 0x4f && _is(tail, i, 'OggS')) {
      final samples = _le(tail, i + 6, 8) - skip;
      if (samples > 0) tags.durationMs = samples * 1000 ~/ rate;
      break;
    }
  }
  if (packets.length < 2) return;
  if (_is(packets[1], 0, 'OpusTags')) {
    _vorbisComment(packets[1], 8, tags);
  } else if (_is(packets[1], 1, 'vorbis')) {
    _vorbisComment(packets[1], 7, tags);
  }
}

// ----------------------------------------------------------------------- WAV

void _wav(_Reader r, int pos, Tags tags) {
  var bytesPerSecond = 0;
  while (true) {
    final h = r.at(pos, 8);
    if (h.length < 8) return;
    final len = _le(h, 4, 4), body = pos + 8;
    if (_is(h, 0, 'fmt ')) {
      bytesPerSecond = _le(r.at(body, 16), 8, 4);
    } else if (_is(h, 0, 'data') && bytesPerSecond > 0) {
      tags.durationMs = min(len, r.length - body) * 1000 ~/ bytesPerSecond;
    } else if (_is(h, 0, 'id3 ') || _is(h, 0, 'ID3 ')) {
      _id3v2(r, body, tags);
    } else if (_is(h, 0, 'LIST') && len <= _maxText) {
      final b = r.at(body, len);
      if (_is(b, 0, 'INFO')) {
        for (var i = 4; i + 8 <= b.length;) {
          final n = _le(b, i + 4, 4);
          final field = const {
            'INAM': 'title', 'IART': 'artist', 'IPRD': 'album',
            'ITRK': 'track', 'IPRT': 'track', //
          }[latin1.decode(b.sublist(i, i + 4))];
          if (field != null) {
            tags.put(field, _utf8(b.sublist(i + 8, min(i + 8 + n, b.length))));
          }
          i += 8 + n + (n & 1);
        }
      }
    }
    pos = body + len + (len & 1);
  }
}

// ----------------------------------------------------------------- MP4 / M4A

const _mp4Fields = {
  '\u00a9nam': 'title', '\u00a9ART': 'artist', '\u00a9alb': 'album',
  'aART': 'albumartist', 'trkn': 'track', 'disk': 'disc', //
};

void _mp4(_Reader r, int pos, int end, Tags tags, int depth) {
  while (pos + 8 <= end) {
    final h = r.at(pos, 16);
    if (h.length < 8) return;
    var size = _be(h, 0, 4), head = 8;
    if (size == 1 && h.length == 16) {
      size = _be(h, 8, 8);
      head = 16;
    } else if (size == 0) {
      size = end - pos;
    }
    if (size < head) return;
    final type = latin1.decode(h.sublist(4, 8));
    final body = pos + head, stop = min(pos + size, end);
    if (depth < 8 && const {'moov', 'udta', 'ilst'}.contains(type)) {
      _mp4(r, body, stop, tags, depth + 1);
    } else if (type == 'meta') {
      // Usually has a 4-byte version field; QuickTime files leave it out.
      final skip = _is(r.at(body, 8), 4, 'hdlr') ? 0 : 4;
      _mp4(r, body + skip, stop, tags, depth + 1);
    } else if (type == 'mvhd') {
      final b = r.at(body, 32);
      final v1 = b[0] == 1;
      final scale = _be(b, v1 ? 20 : 12, 4);
      final length = v1 ? _be(b, 24, 8) : _be(b, 16, 4);
      if (scale > 0) tags.durationMs = length * 1000 ~/ scale;
    } else if (_mp4Fields[type] case final field?
        when stop - body > 16 && stop - body <= _maxText) {
      final b = r.at(body, stop - body); // holds one "data" box
      if (_is(b, 4, 'data')) {
        final value = b.sublist(16, min(_be(b, 0, 4), b.length));
        if (field == 'track' || field == 'disc') {
          if (value.length >= 4) tags.put(field, '${_be(value, 2, 2)}');
        } else {
          tags.put(field, _utf8(value));
        }
      }
    }
    pos += size;
  }
}
