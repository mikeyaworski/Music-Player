import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'playlists.dart' show decodeM3u;
import 'song.dart';

/// Folder in the music folder for what isn't a song or a playlist but should
/// still sync between devices.
const configFolder = 'Config';

/// Songs to download some other time, as the user typed them: a text file with
/// one per line. It syncs, so a song noted on the phone turns up on the
/// computer.
class LaterList extends ChangeNotifier {
  static const fileName = 'download-later.txt';

  Directory? _dir;
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  List<String> songs = const [];

  File get _file => File(joinPath(_dir!.path, fileName));

  void open(String root) {
    _dir = Directory(joinPath(root, configFolder));
    _watch?.cancel();
    _watch = null;
    reload();
  }

  void _startWatching() {
    if (_watch != null || !_dir!.existsSync()) return;
    try {
      _watch = _dir!.watch().listen(
        (_) {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 400), reload);
        },
        onError: (_) => _watch = null,
        onDone: () => _watch = null,
      );
    } on FileSystemException {
      // Not supported here; the list still reloads when the app is reopened.
    }
  }

  void reload() {
    final dir = _dir;
    if (dir == null) return;
    try {
      final list = _read();
      // If two devices added songs before they synced, keep them all.
      final conflict = RegExp(
        r'[/\\]download-later\.sync-conflict-[^/\\]*\.txt$',
      );
      final others = [
        if (dir.existsSync())
          for (final f in dir.listSync().whereType<File>())
            if (conflict.hasMatch(f.path)) f,
      ];
      var changed = false;
      for (final f in others) {
        if (_addMissing(list, _lines(f))) changed = true;
      }
      if (changed) _write(list);
      for (final f in others) {
        f.deleteSync();
      }
      songs = list;
    } on FileSystemException {
      // Being replaced by a sync right now: keep showing what we have.
    }
    _startWatching();
    notifyListeners();
  }

  static List<String> _lines(File f) => [
    for (final l in decodeM3u(f.readAsBytesSync()).split(RegExp(r'[\r\n]+')))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  static bool _addMissing(List<String> list, Iterable<String> more) {
    final have = {for (final l in list) l.toLowerCase()}, n = list.length;
    list.addAll(more.where((l) => have.add(l.toLowerCase())));
    return list.length > n;
  }

  // Edits start from what is on disk, as it may just have been synced.
  List<String> _read() => _file.existsSync() ? _lines(_file) : [];

  void _write(List<String> list) =>
      writeAtomically(_file, list.map((l) => '$l\n').join());

  static String _tidy(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  bool hasAll(Iterable<String> wanted) {
    final have = {for (final s in songs) s.toLowerCase()};
    return wanted.every((s) => have.contains(_tidy(s).toLowerCase()));
  }

  /// Returns false if they were all on the list already.
  bool add(Iterable<String> more) {
    final list = _read();
    final added = _addMissing(list, [
      for (final s in more)
        if (s.trim().isNotEmpty) _tidy(s),
    ]);
    if (added) _write(list);
    reload();
    return added;
  }

  void remove(String song) {
    final list = _read();
    if (list.remove(song)) _write(list);
    reload();
  }

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}

/// Finds songs in the library that somebody typed from memory: the whole title
/// has to be there, and any other words have to fit the artist or album.
class SongFinder {
  final List<
    ({Song song, Set<String> title, Set<String> artist, Set<String> all})
  >
  _songs;

  SongFinder(Iterable<Song> songs)
    : _songs = [for (final s in songs) _known(s)];

  static ({Song song, Set<String> title, Set<String> artist, Set<String> all})
  _known(Song s) {
    var title = s.title, artist = s.artist;
    final dash = title.indexOf(' - ');
    if (artist.isEmpty && dash > 0) {
      artist = title.substring(0, dash);
      title = title.substring(dash + 3);
    }
    // "(feat. X)" and " - 2011 Remaster" aren't what people remember.
    final short = title
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
        .replaceAll(
          RegExp(
            r'\s-\s.*(remaster|version|edit|mix|live).*$',
            caseSensitive: false,
          ),
          '',
        );
    final main = artist.split(RegExp(r',|&|;|/|\s(?:feat|ft|x)\b')).first;
    return (
      song: s,
      title: _words(_words(short).isEmpty ? title : short),
      artist: _words(main),
      all: _words('${s.title} ${s.artist} ${s.album}'),
    );
  }

  static const _filler = {
    'a', 'an', 'and', 'the', 'by', 'from', 'feat', 'ft', 'song', 'music', //
    'official', 'video', 'audio', 'lyric', 'lyrics', 'hd', 'hq',
  };

  static Set<String> _words(String s) {
    final all = fold(s)
        .replaceAll(RegExp("['\u2019]"), '')
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.isNotEmpty)
        .toSet();
    final telling = all.difference(_filler);
    return telling.isEmpty ? all : telling; // There is a song called "Song".
  }

  Song? find(String typed) {
    final words = _words(typed);
    if (words.isEmpty) return null;
    for (final s in _songs) {
      if (s.title.isEmpty || !words.containsAll(s.title)) continue;
      if (s.all.containsAll(words) ||
          s.artist.isNotEmpty && words.containsAll(s.artist)) {
        return s.song;
      }
    }
    return null;
  }
}
