import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'library.dart';
import 'song.dart';

/// One line of a playlist. It stays in the file even while its song is absent
/// from this device.
class PlaylistEntry {
  /// Relative to the music folder, or a URL that is kept but never opened.
  final String path;

  /// "Artist - Title" as stored in the file; shown when the song is missing.
  final String label;
  final int seconds;
  PlaylistEntry(this.path, {this.label = '', this.seconds = -1});

  PlaylistEntry.of(Song s)
    : path = s.path,
      label = s.artist.isEmpty ? s.title : '${s.artist} - ${s.title}',
      seconds = s.durationMs > 0 ? (s.durationMs / 1000).round() : -1;
}

class Playlist {
  final String name;
  final File file;
  final List<PlaylistEntry> entries;
  Playlist(this.name, this.file, this.entries);
}

/// A second version of a playlist that Syncthing created because two devices
/// changed it at the same time.
class PlaylistConflict {
  final String name;
  final File file;
  final List<PlaylistEntry> entries;
  PlaylistConflict(this.name, this.file, this.entries);
}

final _conflictName = RegExp(
  r'^(.+)\.sync-conflict-\d{8}-\d{6}(?:-[A-Z0-9]+)?$',
);

String decodeM3u(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes); // Common in old .m3u files.
  }
}

List<PlaylistEntry> parseM3u(String text, String root) {
  final entries = <PlaylistEntry>[];
  final base = root.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  var label = '', seconds = -1;
  if (text.startsWith('\ufeff')) text = text.substring(1);
  for (final raw in text.split(RegExp(r'\r\n|\r|\n'))) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) continue;
    if (line.startsWith('#')) {
      final m = RegExp(r'^#EXTINF:\s*(-?\d+)[^,]*,(.*)$').firstMatch(line);
      if (m != null) {
        seconds = int.parse(m.group(1)!);
        label = m.group(2)!.trim();
      }
      continue;
    }
    entries.add(
      PlaylistEntry(_resolve(line, base), label: label, seconds: seconds),
    );
    label = '';
    seconds = -1;
  }
  return entries;
}

/// Turns a path written relative to the playlist folder into one relative to
/// the music folder.
String _resolve(String line, String base) {
  if (line.contains('://')) return line;
  var p = line.replaceAll('\\', '/');
  if (p.toLowerCase().startsWith('${base.toLowerCase()}/')) {
    return p.substring(base.length + 1);
  }
  if (p.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(p)) return p;
  final parts = [playlistFolder];
  for (final part in p.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..' && parts.isNotEmpty && parts.last != '..') {
      parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return parts.join('/');
}

String formatM3u(List<PlaylistEntry> entries) {
  final out = StringBuffer('#EXTM3U\n');
  for (final e in entries) {
    if (e.label.isNotEmpty || e.seconds >= 0) {
      final label = e.label.replaceAll(RegExp(r'[\r\n]+'), ' ');
      out.write('#EXTINF:${e.seconds},$label\n');
    }
    final fixed =
        e.path.contains('://') ||
        e.path.startsWith('/') ||
        RegExp(r'^[A-Za-z]:/').hasMatch(e.path);
    out.write('${fixed ? '' : '../'}${e.path}\n');
  }
  return out.toString();
}

/// Explains why [name] can't be a file name on all three systems, or null.
String? playlistNameProblem(String name) {
  if (name.isEmpty) return 'Enter a name';
  if (name.length > 100) return 'That name is too long';
  if (RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name)) {
    return 'Can\'t contain < > : " / \\ | ? *';
  }
  if (name.startsWith('.') || name.endsWith('.')) {
    return 'Can\'t start or end with a dot';
  }
  if (RegExp(
        r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$',
        caseSensitive: false,
      ).hasMatch(name) ||
      name.contains('.sync-conflict-')) {
    return 'That name is reserved';
  }
  return null;
}

/// Playlists as plain .m3u8 files, one each, inside the music folder.
class PlaylistStore extends ChangeNotifier {
  String? _root;
  Directory? _dir;
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  List<Playlist> playlists = const [];
  List<PlaylistConflict> conflicts = const [];

  Playlist? named(String name) =>
      playlists.where((p) => p.name == name).firstOrNull;

  /// The playlist of liked songs: one like any other, made by the first like.
  /// Paths are compared like [Library.find] does.
  static const likedName = 'Liked';
  Set<String> _liked = const {};

  bool isLiked(Song s) => _liked.contains(s.path.toLowerCase());

  void setLiked(List<Song> songs, bool on) {
    if (on) return addMissing(likedName, songs);
    if (_sameName(likedName) case final p?) remove(p, songs);
  }

  /// How many of [songs] are in [p].
  static int countIn(Playlist p, List<Song> songs) {
    final have = {for (final e in p.entries) e.path.toLowerCase()};
    return songs.where((s) => have.contains(s.path.toLowerCase())).length;
  }

  /// Takes [songs] out of [p], wherever they are in it.
  void remove(Playlist p, List<Song> songs) {
    final paths = {for (final s in songs) s.path.toLowerCase()};
    _edit(
      p,
      (list) => list.removeWhere((e) => paths.contains(e.path.toLowerCase())),
    );
  }

  /// Puts [to] in the place of [from] in every playlist.
  void replace(Song from, Song to) {
    bool same(PlaylistEntry e, Song s) =>
        e.path.toLowerCase() == s.path.toLowerCase();
    for (final p in [...playlists]) {
      if (!p.entries.any((e) => same(e, from))) continue;
      _edit(p, (list) {
        // It may have been added by hand already.
        list.removeWhere((e) => same(e, to));
        for (var i = 0; i < list.length; i++) {
          if (same(list[i], from)) list[i] = PlaylistEntry.of(to);
        }
      });
    }
  }

  void open(String root) {
    flush();
    _root = root;
    _dir = Directory(joinPath(root, playlistFolder));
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
      // Not supported here; playlists still reload when the app is reopened.
    }
  }

  void reload() {
    final dir = _dir;
    if (dir == null) return;
    if (_moves.isNotEmpty) return flush(); // Which reloads.
    final lists = <Playlist>[], clashes = <PlaylistConflict>[];
    if (dir.existsSync()) {
      final List<FileSystemEntity> found;
      try {
        found = dir.listSync(followLinks: false);
      } on FileSystemException {
        return; // Keep showing what we have.
      }
      for (final f in found.whereType<File>()) {
        final fileName = f.path.replaceAll('\\', '/').split('/').last;
        final ext = fileName.split('.').last.toLowerCase();
        if (fileName.startsWith('.') || ext != 'm3u8' && ext != 'm3u') continue;
        final stem = baseTitle(fileName);
        final List<PlaylistEntry> entries;
        try {
          entries = _read(f);
        } on FileSystemException {
          // Being replaced by a sync right now: keep the old copy for now.
          lists.addAll(playlists.where((p) => p.name == stem));
          continue;
        }
        final clash = _conflictName.firstMatch(stem);
        if (clash != null) {
          clashes.add(PlaylistConflict(clash.group(1)!, f, entries));
        } else if (!lists.any((p) => p.name == stem)) {
          lists.add(Playlist(stem, f, entries));
        }
      }
    }
    _order = _readOrder();
    final place = {for (final (i, name) in _order.indexed) name: i};
    // New ones go last, except for the liked songs.
    int rank(Playlist p) =>
        place[p.name] ?? (p.name == likedName ? -1 : place.length);
    lists.sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : fold(a.name).compareTo(fold(b.name));
    });
    playlists = lists;
    conflicts = clashes;
    _liked = {
      for (final e in _sameName(likedName)?.entries ?? const [])
        e.path.toLowerCase(),
    };
    _startWatching();
    notifyListeners();
  }

  /// The playlist names in the order the user dragged them into; empty for
  /// alphabetical. Kept next to the playlists, so that it syncs too.
  List<String> _order = const [];

  File get _orderFile => File(joinPath(_dir!.path, 'order.txt'));

  List<String> _readOrder() {
    try {
      if (!_orderFile.existsSync()) return const [];
      final names = _orderFile.readAsStringSync().split(RegExp(r'[\r\n]+'));
      return [
        for (final n in names)
          if (n.isNotEmpty) n,
      ];
    } on FileSystemException {
      return _order; // Being replaced by a sync right now.
    }
  }

  void _writeOrder(List<String> names) =>
      writeAtomically(_orderFile, '${names.join('\n')}\n');

  /// Moves a playlist; [to] is its index once it has been taken out.
  void movePlaylist(String name, int to) {
    final names = [for (final p in playlists) p.name];
    final from = names.indexOf(name);
    if (from < 0 || from == to) return;
    names
      ..removeAt(from)
      ..insert(to.clamp(0, names.length), name);
    _writeOrder(names);
    reload();
  }

  List<PlaylistEntry> _read(File f) =>
      parseM3u(decodeM3u(f.readAsBytesSync()), _root!);

  void _write(File file, List<PlaylistEntry> entries) =>
      writeAtomically(file, formatM3u(entries));

  String? nameProblem(String name, {Playlist? renaming}) =>
      playlistNameProblem(name) ??
      (playlists.any(
            (p) =>
                p.name != renaming?.name &&
                p.name.toLowerCase() == name.toLowerCase(),
          )
          ? 'You already have a playlist with that name'
          : null);

  File _fileFor(String name) => File(joinPath(_dir!.path, '$name.m3u8'));

  Playlist create(String name, [List<Song> songs = const []]) {
    _write(_fileFor(name), _missingFrom(const [], songs));
    reload();
    return named(name)!;
  }

  void rename(Playlist p, String name) {
    flush();
    final ext = p.file.path.split('.').last;
    p.file.renameSync(joinPath(_dir!.path, '$name.$ext'));
    if (_order.contains(p.name)) {
      _writeOrder([for (final n in _order) n == p.name ? name : n]);
    }
    reload();
  }

  void delete(Playlist p) {
    flush();
    p.file.deleteSync();
    reload();
  }

  /// Applies [change] to what is on disk now, not to what was last shown, so
  /// an edit that just arrived from another device isn't overwritten.
  void _edit(Playlist p, void Function(List<PlaylistEntry>) change) {
    flush();
    final entries = p.file.existsSync() ? _read(p.file) : [...p.entries];
    final before = formatM3u(entries);
    change(entries);
    // An untouched file has nothing to sync.
    if (formatM3u(entries) != before) _write(p.file, entries);
    reload();
  }

  /// The songs that [list] lacks, each once.
  static List<PlaylistEntry> _missingFrom(
    List<PlaylistEntry> list,
    List<Song> songs,
  ) {
    final have = {for (final e in list) e.path};
    return [
      for (final s in songs)
        if (have.add(s.path)) PlaylistEntry.of(s),
    ];
  }

  /// Adds the songs that aren't in the playlist yet and returns how many.
  int add(Playlist p, List<Song> songs) {
    var added = 0;
    _edit(p, (list) {
      final extra = _missingFrom(list, songs);
      added = extra.length;
      list.addAll(extra);
    });
    return added;
  }

  /// Removes the entries at [indexes] of [p] as shown on screen.
  void removeAt(Playlist p, Set<int> indexes) {
    final targets = [for (final i in indexes) _key(p.entries, i)];
    _edit(p, (list) {
      final drop = {for (final t in targets) _locate(list, t)};
      for (var i = list.length - 1; i >= 0; i--) {
        if (drop.contains(i)) list.removeAt(i);
      }
    });
  }

  /// Moves an entry; [to] is its index once it has been taken out.
  void move(Playlist p, int from, int to) {
    final target = _key(p.entries, from);
    _edit(p, (list) {
      final i = _locate(list, target);
      if (i < 0) return;
      final e = list.removeAt(i);
      list.insert(to.clamp(0, list.length), e);
    });
  }

  /// Moves entries so that they sit together in front of the one at [before],
  /// or at the end if [before] is the length of the list.
  void moveBefore(Playlist p, Set<int> indexes, int before) {
    final moving = [
      for (final i in indexes.toList()..sort()) _key(p.entries, i),
    ];
    var at = before;
    while (indexes.contains(at)) {
      at++;
    }
    final anchor = at < p.entries.length ? _key(p.entries, at) : null;
    _edit(p, (list) {
      final from = {for (final m in moving) _locate(list, m)}
          .where((i) => i >= 0)
          .toList();
      final target = anchor == null ? -1 : _locate(list, anchor);
      final to = target < 0 ? list.length : target;
      final taken = [for (final i in from) list[i]];
      for (final i in from.toList()..sort((a, b) => b - a)) {
        list.removeAt(i);
      }
      list.insertAll(to - from.where((i) => i < to).length, taken);
    });
  }

  // Steps that are shown already but not yet in the file, and the playlist.
  final List<void Function(List<PlaylistEntry>)> _moves = [];
  Playlist? _moved;
  Timer? _movesTimer;

  /// Called if the steps couldn't be saved, as that happens later.
  void Function(FileSystemException e) onSaveFailed = (_) {};

  /// Moves entries one place up or down, each of them by itself. Holding down
  /// a key does this many times a second, so the file is only written, and
  /// synced, once it stops.
  void step(Playlist p, Set<int> indexes, {required bool up}) {
    if (_moved != null && _moved!.name != p.name) flush();
    final list = named(p.name);
    if (list == null) return;
    final keys = [for (final i in indexes) _key(list.entries, i)];
    void change(List<PlaylistEntry> list) {
      final at = {for (final k in keys) _locate(list, k)}..remove(-1);
      final by = up ? -1 : 1, n = list.length;
      for (var k = 0; k < n; k++) {
        final i = up ? k : n - 1 - k, to = i + by;
        // Those at the edge stay, and so do the ones right behind them.
        if (!at.contains(i) || to < 0 || to >= n || at.contains(to)) continue;
        final e = list[i];
        list[i] = list[to];
        list[to] = e;
        at
          ..remove(i)
          ..add(to);
      }
    }

    change(list.entries);
    _moves.add(change);
    _moved = list;
    _movesTimer?.cancel();
    _movesTimer = Timer(const Duration(milliseconds: 500), flush);
    notifyListeners();
  }

  /// Saves what [step] did.
  void flush() {
    final p = _moved, moves = [..._moves];
    _movesTimer?.cancel();
    _moves.clear();
    _moved = null;
    if (p == null) return;
    try {
      _edit(p, (list) {
        for (final move in moves) {
          move(list);
        }
      });
    } on FileSystemException catch (e) {
      reload();
      onSaveFailed(e);
    }
  }

  /// Adds the songs a playlist doesn't have yet, creating it if necessary.
  void addMissing(String wantedName, List<Song> songs) {
    var name = wantedName
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
    if (name.length > 100) name = name.substring(0, 100).trim();
    if (playlistNameProblem(name) != null) name = 'Imported playlist';
    final existing = _sameName(name);
    if (existing == null) {
      create(name, songs);
      return;
    }
    add(existing, songs);
  }

  Playlist? _sameName(String name) => playlists
      .where((p) => p.name.toLowerCase() == name.toLowerCase())
      .firstOrNull;

  /// The playlists here that have the name of one in [incoming] but not the
  /// same songs in the same order.
  List<String> differing(Map<String, List<PlaylistEntry>> incoming) => [
    for (final MapEntry(key: name, value: entries) in incoming.entries)
      if (_sameName(name) case final p?
          when !listEquals(
            [for (final e in p.entries) e.path],
            [for (final e in entries) e.path],
          ))
        p.name,
  ];

  /// Adds the playlists of a backup. One that already exists either gets the
  /// songs it lacks, or with [replace] becomes the backup's version. Playlists
  /// that aren't in the backup stay.
  void restore(
    Map<String, List<PlaylistEntry>> incoming, {
    required bool replace,
  }) {
    flush();
    final changed = differing(incoming);
    final here = [for (final p in playlists) p.name];
    final names = <String>[];
    incoming.forEach((name, entries) {
      final p = _sameName(name);
      names.add(p?.name ?? name);
      if (p == null) {
        _write(_fileFor(name), entries);
      } else if (changed.contains(p.name)) {
        final list = replace ? <PlaylistEntry>[] : _read(p.file);
        final have = {for (final e in list) e.path};
        list.addAll(replace ? entries : entries.where((e) => have.add(e.path)));
        _write(p.file, list);
      }
    });
    final order = {...replace ? names : here, ...replace ? here : names};
    if (!listEquals(order.toList(), here)) _writeOrder(order.toList());
    reload();
  }

  // An entry is identified by its path plus which repeat of that path it is.
  static (String, int) _key(List<PlaylistEntry> list, int index) => (
    list[index].path,
    list.take(index).where((e) => e.path == list[index].path).length,
  );

  static int _locate(List<PlaylistEntry> list, (String, int) key) {
    var nth = 0;
    for (var i = 0; i < list.length; i++) {
      if (list[i].path == key.$1 && nth++ == key.$2) return i;
    }
    return -1;
  }

  void resolveKeepCurrent(PlaylistConflict c) {
    if (named(c.name) == null) return resolveUseOther(c);
    c.file.deleteSync();
    reload();
  }

  void resolveUseOther(PlaylistConflict c) {
    flush();
    _write(named(c.name)?.file ?? _fileFor(c.name), _read(c.file));
    c.file.deleteSync();
    reload();
  }

  /// Keeps the current order and appends songs only the other version has.
  void resolveMerge(PlaylistConflict c) {
    flush();
    final current = named(c.name);
    if (current == null) return resolveUseOther(c);
    final merged = _read(current.file);
    final have = {for (final e in merged) e.path};
    merged.addAll(_read(c.file).where((e) => have.add(e.path)));
    _write(current.file, merged);
    c.file.deleteSync();
    reload();
  }

  @override
  void dispose() {
    flush();
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
