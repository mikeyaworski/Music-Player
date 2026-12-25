/// One indexed audio file. [path] is relative to the music folder and always
/// uses forward slashes, so the same value identifies the song on any device.
class Song {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int track;
  final int disc;
  final int durationMs;
  final int size;
  final int modifiedMs;

  /// Lower-cased, accent-free text that searches run against.
  late final String searchText = fold('$title $artist $album $path');
  late final String titleKey = fold(title);
  late final String artistKey = fold(artist);
  late final String albumKey = fold(album);

  Song({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.track = 0,
    this.disc = 0,
    this.durationMs = 0,
    this.size = 0,
    this.modifiedMs = 0,
  });

  String get subtitle => [artist, album].where((s) => s.isNotEmpty).join(' · ');

  List<Object> toJson() => [
    path,
    title,
    artist,
    album,
    track,
    disc,
    durationMs,
    size,
    modifiedMs,
  ];

  factory Song.fromJson(List<dynamic> j) => Song(
    path: j[0] as String,
    title: j[1] as String,
    artist: j[2] as String,
    album: j[3] as String,
    track: j[4] as int,
    disc: j[5] as int,
    durationMs: j[6] as int,
    size: j[7] as int,
    modifiedMs: j[8] as int,
  );
}

/// File name without folders or extension.
String baseTitle(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

const _accents = {
  'a': 'àáâãäåāăą',
  'c': 'çćĉċč',
  'd': 'ďđð',
  'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ',
  'h': 'ĥħ',
  'i': 'ìíîïĩīĭįı',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľŀł',
  'n': 'ñńņň',
  'o': 'òóôõöøōŏő',
  'r': 'ŕŗř',
  's': 'śŝşšș',
  't': 'ţťŧț',
  'u': 'ùúûüũūŭůűų',
  'w': 'ŵ',
  'y': 'ýÿŷ',
  'z': 'źżž',
  'ss': 'ß',
  'ae': 'æ',
  'oe': 'œ',
  "'": '’‘',
};
final _accentMap = {
  for (final e in _accents.entries)
    for (final r in e.value.runes) r: e.key,
};

/// Lower-cases and strips common accents, so "beyonce" finds "Beyoncé".
String fold(String s) {
  final out = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    if (r >= 0x300 && r <= 0x36f) continue; // combining accents
    final mapped = r < 0x80 ? null : _accentMap[r];
    if (mapped != null) {
      out.write(mapped);
    } else {
      out.writeCharCode(r);
    }
  }
  return out.toString();
}
