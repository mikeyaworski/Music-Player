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

  /// When it was put in the playlist, in UTC. Null for those from before the app
  /// kept this, and from other programs.
  final DateTime? added;
  PlaylistEntry(this.path, {this.label = '', this.seconds = -1, this.added});

  PlaylistEntry.of(Song s, {this.added})
    : path = composed(s.path), // As other devices and programs know it.
      label = s.artist.isEmpty ? s.title : '${s.artist} - ${s.title}',
      seconds = s.durationMs > 0 ? (s.durationMs / 1000).round() : -1;
}

class Playlist {
  final String name;
  final File file;
  final List<PlaylistEntry> entries;

  /// The folder it is grouped in, or empty. One in the archive remembers where
  /// it was.
  final String folder;
  final bool archived;
  Playlist(
    this.name,
    this.file,
    this.entries, {
    this.folder = '',
    this.archived = false,
  });

  /// Where it is within the folder of playlists; empty for the top.
  String get place => placeOf(folder, archived: archived);

  static String placeOf(String folder, {bool archived = false}) =>
      [if (archived) archiveFolder, if (folder.isNotEmpty) folder].join('/');

  bool matches(PlaylistSearch search) => search.matches('$name $folder');
}

/// Finds playlists by their name or folder: every word has to be in there.
class PlaylistSearch {
  final List<String> _words;
  PlaylistSearch(String text)
    : _words = fold(text).split(RegExp(r'\s+'))..removeWhere((w) => w.isEmpty);

  bool get isEmpty => _words.isEmpty;

  bool matches(String text) {
    final folded = fold(text);
    return _words.every(folded.contains);
  }
}

/// A second version of a playlist, because two devices changed it at the same
/// time. Syncthing keeps it next to the playlist, or if one of the devices moved
/// the playlist to another folder, it is there under the same name.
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

/// Folder in [playlistFolder] for playlists that are out of the way. Inside it
/// they are in the same folders as before.
const archiveFolder = 'Archive';

/// Starts the line with [PlaylistEntry.added]. Other players take it for a
/// comment.
const _addedTag = '#ADDED:';

/// [place] is the folder of the file within the one for playlists.
List<PlaylistEntry> parseM3u(String text, String root, [String place = '']) {
  final entries = <PlaylistEntry>[];
  final base = root.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  var label = '', seconds = -1;
  DateTime? added;
  if (text.startsWith('\ufeff')) text = text.substring(1);
  for (final raw in text.split(RegExp(r'\r\n|\r|\n'))) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) continue;
    if (line.startsWith('#')) {
      final m = RegExp(r'^#EXTINF:\s*(-?\d+)[^,]*,(.*)$').firstMatch(line);
      if (m != null) {
        seconds = int.parse(m.group(1)!);
        label = m.group(2)!.trim();
      } else if (line.startsWith(_addedTag)) {
        added = DateTime.tryParse(line.substring(_addedTag.length).trim())
            ?.toUtc();
      }
      continue;
    }
    entries.add(
      PlaylistEntry(
        _resolve(line, base, place),
        label: label,
        seconds: seconds,
        added: added,
      ),
    );
    label = '';
    seconds = -1;
    added = null;
  }
  return entries;
}

/// Turns a path written relative to the playlist's folder into one relative to
/// the music folder.
String _resolve(String line, String base, String place) {
  if (line.contains('://')) return line;
  var p = line.replaceAll('\\', '/');
  if (p.toLowerCase().startsWith('${base.toLowerCase()}/')) {
    return p.substring(base.length + 1);
  }
  if (p.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(p)) return p;
  final parts = [playlistFolder, if (place.isNotEmpty) ...place.split('/')];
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

String formatM3u(List<PlaylistEntry> entries, [String place = '']) {
  final up = '../' * (place.isEmpty ? 1 : place.split('/').length + 1);
  final out = StringBuffer('#EXTM3U\n');
  for (final e in entries) {
    // First, as some players want the next line right before the song.
    if (e.added case final added?) {
      out.write('$_addedTag${added.toIso8601String()}\n');
    }
    if (e.label.isNotEmpty || e.seconds >= 0) {
      final label = e.label.replaceAll(RegExp(r'[\r\n]+'), ' ');
      out.write('#EXTINF:${e.seconds},$label\n');
    }
    final fixed =
        e.path.contains('://') ||
        e.path.startsWith('/') ||
        RegExp(r'^[A-Za-z]:/').hasMatch(e.path);
    out.write('${fixed ? '' : up}${e.path}\n');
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

/// Playlists as plain .m3u8 files, one each, inside the music folder. They can
/// be in folders, one level deep. A name is only used once across all of them.
class PlaylistStore extends ChangeNotifier {
  String? _root;
  Directory? _dir;
  final Map<String, StreamSubscription<FileSystemEvent>> _watches = {};
  Timer? _debounce;

  /// In the order they are shown, which is that of [top].
  List<Playlist> playlists = const [];
  List<Playlist> archived = const [];
  List<Playlist> get all => [...playlists, ...archived];

  /// Also the empty ones.
  List<String> folders = const [];

  /// What isn't inside a folder: playlists, and the names of the folders.
  List<Object> top = const [];

  /// What a playlist or folder is called in the order. No playlist can have a
  /// slash in its name.
  static String keyOf(Object item) => item is Playlist ? item.name : '$item/';

  List<Playlist> inFolder(String folder) => [
    for (final p in playlists)
      if (p.folder == folder) p,
  ];

  List<PlaylistConflict> conflicts = const [];

  /// Also finds archived ones.
  Playlist? named(String name) => all.where((p) => p.name == name).firstOrNull;

  /// The playlist of liked songs: one like any other, made by the first like.
  /// Paths are compared like [Library.find] does.
  static const likedName = 'Liked';
  Set<String> _liked = const {};

  bool isLiked(Song s) => _liked.contains(pathKey(s.path));

  void setLiked(List<Song> songs, bool on) {
    final p = _sameName(likedName);
    if (!on) {
      if (p != null) remove(p, songs);
    } else if (p == null) {
      create(likedName, songs);
    } else {
      add(p, songs); // Stays in the archive if it is there.
    }
  }

  /// How many of [songs] are in [p].
  static int countIn(Playlist p, List<Song> songs) {
    final have = {for (final e in p.entries) pathKey(e.path)};
    return songs.where((s) => have.contains(pathKey(s.path))).length;
  }

  /// Takes [songs] out of [p], wherever they are in it.
  void remove(Playlist p, List<Song> songs) {
    final paths = {for (final s in songs) pathKey(s.path)};
    _edit(
      p,
      (list) => list.removeWhere((e) => paths.contains(pathKey(e.path))),
    );
  }

  /// Puts [to] in the place of [from] in every playlist.
  void replace(Song from, Song to) {
    bool same(PlaylistEntry e, Song s) => pathKey(e.path) == pathKey(s.path);
    for (final p in all) {
      if (!p.entries.any((e) => same(e, from))) continue;
      _edit(p, (list) {
        // It may have been added by hand already.
        list.removeWhere((e) => same(e, to));
        for (var i = 0; i < list.length; i++) {
          if (same(list[i], from)) {
            list[i] = PlaylistEntry.of(to, added: list[i].added);
          }
        }
      });
    }
  }

  void open(String root) {
    flush();
    _root = root;
    _dir = Directory(joinPath(root, playlistFolder));
    _stopWatching();
    reload();
  }

  /// Only these can watch a folder along with what is in it. A folder that is
  /// watched itself couldn't be renamed on Windows.
  static final _watchesAll = Platform.isWindows || Platform.isMacOS;

  void _startWatching(List<Directory> places) {
    final paths = {for (final d in places) d.path};
    for (final gone in {..._watches.keys}.difference(paths)) {
      _watches.remove(gone)!.cancel();
    }
    for (final d in places) {
      if (_watches.containsKey(d.path)) continue;
      try {
        _watches[d.path] = d
            .watch(recursive: _watchesAll)
            .listen(
              (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), reload);
              },
              onError: (_) => _watches.remove(d.path),
              onDone: () => _watches.remove(d.path),
            );
      } on FileSystemException {
        // Not supported here; playlists still reload when the app is reopened.
      }
    }
  }

  void _stopWatching() {
    for (final w in _watches.values) {
      w.cancel();
    }
    _watches.clear();
  }

  static String _lastPart(FileSystemEntity f) =>
      f.path.replaceAll('\\', '/').split('/').last;

  void reload() {
    final dir = _dir;
    if (dir == null) return;
    if (_moves.isNotEmpty) return flush(); // Which reloads.
    final lists = <Playlist>[], clashes = <PlaylistConflict>[];
    final groups = <String>[], watched = <Directory>[];

    void readFile(File f, String folder, bool isArchive) {
      final fileName = _lastPart(f);
      final ext = fileName.split('.').last.toLowerCase();
      if (fileName.startsWith('.') || ext != 'm3u8' && ext != 'm3u') return;
      final stem = baseTitle(fileName);
      final List<PlaylistEntry> entries;
      try {
        entries = _read(f);
      } on FileSystemException {
        // Being replaced by a sync right now: keep the old copy for now.
        if (!lists.any((p) => p.name == stem)) {
          lists.addAll(all.where((p) => p.file.path == f.path));
        }
        return;
      }
      final clash = _conflictName.firstMatch(stem);
      if (clash != null) {
        clashes.add(PlaylistConflict(clash.group(1)!, f, entries));
        return;
      }
      final p = Playlist(stem, f, entries, folder: folder, archived: isArchive);
      final same = lists.where((l) => l.name == stem).firstOrNull;
      if (same == null) {
        lists.add(p);
      } else if (same.place != p.place) {
        clashes.add(PlaylistConflict(stem, f, entries));
      }
    }

    void readFolder(Directory d, String folder, {bool isArchive = false}) {
      final found = d.listSync(followLinks: false);
      watched.add(d);
      for (final f in found.whereType<File>()) {
        readFile(f, folder, isArchive);
      }
      if (folder.isNotEmpty) return;
      final inside = [
        for (final e in found.whereType<Directory>())
          if (!_lastPart(e).startsWith('.')) (_lastPart(e), e),
      ]..sort((a, b) => fold(a.$1).compareTo(fold(b.$1)));
      Directory? archive;
      for (final (name, e) in inside) {
        if (!isArchive && _isArchive(name)) {
          archive = e;
          continue;
        }
        if (!isArchive) groups.add(name);
        readFolder(e, name, isArchive: isArchive);
      }
      // Last, so that of two versions the one in use is the current one.
      if (archive != null) readFolder(archive, '', isArchive: true);
    }

    if (dir.existsSync()) {
      try {
        readFolder(dir, '');
      } on FileSystemException {
        return; // Keep showing what we have.
      }
    }
    _order = _readOrder();
    final place = {for (final (i, name) in _order.indexed) name: i};
    // New ones go last, except for the liked songs and folders.
    int rank(Object item) =>
        place[composed(keyOf(item))] ??
        (item is! Playlist
            ? -2
            : item.name == likedName
            ? -1
            : place.length);
    final sorted = <Object>[...lists, ...groups]
      ..sort((a, b) {
        final c = rank(a).compareTo(rank(b));
        return c != 0 ? c : fold(keyOf(a)).compareTo(fold(keyOf(b)));
      });
    lists
      ..clear()
      ..addAll(sorted.whereType<Playlist>());
    _names = [for (final item in sorted) keyOf(item)];
    folders = [...sorted.whereType<String>()];
    top = [
      for (final item in sorted)
        if (item is! Playlist || !item.archived && item.folder.isEmpty) item,
    ];
    playlists = [
      for (final item in top)
        if (item is Playlist)
          item
        else
          for (final p in lists)
            if (!p.archived && p.folder == item) p,
    ];
    archived = [
      for (final p in lists)
        if (p.archived) p,
    ];
    conflicts = clashes;
    _liked = {
      for (final e in _sameName(likedName)?.entries ?? const [])
        pathKey(e.path),
    };
    _startWatching(_watchesAll ? watched.take(1).toList() : watched);
    notifyListeners();
  }

  /// The playlists and folders, see [keyOf], in the order the user dragged them
  /// into; empty for alphabetical. Kept next to the playlists, so that it syncs too.
  List<String> _order = const [];

  /// All of them in that order, whatever folder they are in.
  List<String> _names = const [];
  List<String> get order => List.unmodifiable(_names);

  File get _orderFile => File(joinPath(_dir!.path, 'order.txt'));

  List<String> _readOrder() {
    try {
      if (!_orderFile.existsSync()) return const [];
      final names = _orderFile.readAsStringSync().split(RegExp(r'[\r\n]+'));
      return [
        for (final n in names)
          if (n.isNotEmpty) composed(n),
      ];
    } on FileSystemException {
      return _order; // Being replaced by a sync right now.
    }
  }

  void _writeOrder(List<String> names) =>
      writeAtomically(_orderFile, '${composed(names.join('\n'))}\n');

  /// Moves a playlist to [folder], in front of what has the key [before] or to
  /// the end.
  void movePlaylist(String name, {String folder = '', String? before}) {
    if (name == before) return;
    final p = named(name);
    if (p == null) return;
    moveToFolder(p, folder);
    _putBefore(name, before);
  }

  /// Moves a folder, like [movePlaylist] at the top.
  void moveFolder(String folder, {String? before}) =>
      _putBefore(keyOf(folder), before);

  void _putBefore(String key, String? before) {
    if (key == before) return;
    final names = [..._names]..remove(key);
    final at = before == null ? -1 : names.indexOf(before);
    names.insert(at < 0 ? names.length : at, key);
    if (listEquals(names, _names)) return;
    _writeOrder(names);
    reload();
  }

  /// Creates the folder if necessary; an empty [folder] is the top.
  void moveToFolder(Playlist p, String folder) {
    if (p.folder == folder && !p.archived) return;
    flush();
    _relocate(p.file, folder);
    reload();
  }

  void archive(Playlist p) {
    flush();
    _relocate(p.file, Playlist.placeOf(p.folder, archived: true));
    reload();
  }

  /// Puts it back in the folder it was in.
  void unarchive(Playlist p) {
    flush();
    _relocate(p.file, p.folder);
    if (p.folder.isNotEmpty) {
      try {
        p.file.parent.deleteSync();
      } on FileSystemException {
        // There are more in it.
      }
    }
    reload();
  }

  static bool _isArchive(String name) =>
      name.toLowerCase() == archiveFolder.toLowerCase();

  String? folderProblem(String name, {String? renaming}) {
    if (playlistNameProblem(name) case final problem?) return problem;
    if (_isArchive(name)) return 'That name is reserved';
    return folders.any((f) => f != renaming && pathKey(f) == pathKey(name))
        ? 'You already have a folder with that name'
        : null;
  }

  void createFolder(String name) {
    _folderAt(name).createSync(recursive: true);
    reload();
  }

  void renameFolder(String folder, String name) {
    flush();
    _folderAt(folder).renameSync(_folderAt(name).path);
    _renameInOrder(keyOf(folder), keyOf(name));
    // These go back to it when they leave the archive.
    _emptyArchived(folder, Playlist.placeOf(name, archived: true));
    reload();
  }

  /// Takes the playlists out of [folder] and deletes it.
  void removeFolder(String folder) {
    flush();
    final dir = _folderAt(folder);
    for (final f in dir.listSync().whereType<File>()) {
      final ext = f.path.split('.').last.toLowerCase();
      if (_lastPart(f).startsWith('.')) continue;
      if (ext == 'm3u8' || ext == 'm3u') _relocate(f, '');
    }
    dir.deleteSync(); // Fails if there is anything else in it.
    _emptyArchived(folder, archiveFolder);
    reload();
  }

  void _emptyArchived(String folder, String place) {
    final inside = archived.where((p) => p.folder == folder).toList();
    for (final p in inside) {
      _relocate(p.file, place);
    }
    if (inside.isEmpty) return;
    try {
      inside.first.file.parent.deleteSync();
    } on FileSystemException {
      // An empty folder in the archive isn't shown.
    }
  }

  Directory _folderAt(String place) =>
      Directory(place.isEmpty ? _dir!.path : joinPath(_dir!.path, place));

  /// The folder [f] is in, within the one for playlists.
  String _placeOf(File f) {
    final path = f.path.replaceAll('\\', '/').substring(_dir!.path.length + 1);
    final end = path.lastIndexOf('/');
    return end < 0 ? '' : path.substring(0, end);
  }

  /// Moves a file to [place]. The paths in it are relative, so they change.
  void _relocate(File f, String place) {
    final to = File('${_folderAt(place).path}/${baseTitle(_lastPart(f))}.m3u8');
    if (to.existsSync()) {
      throw FileSystemException('there is another version in that folder');
    }
    _write(to, _read(f));
    try {
      f.deleteSync();
    } on FileSystemException {
      to.deleteSync(); // Rather than having it twice.
      rethrow;
    }
  }

  List<PlaylistEntry> _read(File f) =>
      parseM3u(decodeM3u(f.readAsBytesSync()), _root!, _placeOf(f));

  void _write(File file, List<PlaylistEntry> entries) =>
      writeAtomically(file, formatM3u(entries, _placeOf(file)));

  String? nameProblem(String name, {Playlist? renaming}) {
    if (playlistNameProblem(name) case final problem?) return problem;
    final same = all
        .where(
          (p) => p.name != renaming?.name && pathKey(p.name) == pathKey(name),
        )
        .firstOrNull;
    if (same == null) return null;
    return same.archived
        ? 'A playlist in the archive has that name'
        : 'You already have a playlist with that name';
  }

  File _fileFor(String name, [String place = '']) =>
      File('${_folderAt(place).path}/$name.m3u8');

  Playlist create(
    String name, [
    List<Song> songs = const [],
    String folder = '',
  ]) {
    _write(_fileFor(name, folder), _missingFrom(const [], songs));
    reload();
    return named(name)!;
  }

  void rename(Playlist p, String name) {
    flush();
    final ext = p.file.path.split('.').last;
    p.file.renameSync('${_folderAt(p.place).path}/$name.$ext');
    _renameInOrder(p.name, name);
    reload();
  }

  void _renameInOrder(String from, String to) {
    final old = composed(from);
    if (!_order.contains(old)) return;
    _writeOrder([for (final n in _order) n == old ? to : n]);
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

  /// Tests set the clock.
  DateTime Function() now = DateTime.now;

  /// The songs that [list] lacks, each once, as added now.
  List<PlaylistEntry> _missingFrom(List<PlaylistEntry> list, List<Song> songs) {
    final have = {for (final e in list) composed(e.path)};
    final time = now().toUtc();
    final second = DateTime.utc(
      time.year,
      time.month,
      time.day, //
      time.hour,
      time.minute,
      time.second,
    );
    return [
      for (final s in songs)
        if (have.add(composed(s.path))) PlaylistEntry.of(s, added: second),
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

  /// Adds the songs a playlist doesn't have yet, creating it if necessary or
  /// taking it out of the archive.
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
    if (existing.archived) unarchive(existing);
    add(named(existing.name)!, songs);
  }

  Playlist? _sameName(String name) =>
      all.where((p) => pathKey(p.name) == pathKey(name)).firstOrNull;

  /// The playlists here that have the name of one in [incoming] but not the
  /// same songs in the same order.
  List<String> differing(Map<String, List<PlaylistEntry>> incoming) => [
    for (final MapEntry(key: name, value: entries) in incoming.entries)
      if (_sameName(name) case final p?
          when !listEquals(
            [for (final e in p.entries) composed(e.path)],
            [for (final e in entries) composed(e.path)],
          ))
        p.name,
  ];

  /// Adds the playlists of a backup. One that already exists either gets the
  /// songs it lacks, or with [replace] becomes the backup's version. Playlists
  /// that aren't in the backup stay. [places] has the folders that new ones go
  /// in; the others stay where they are. [order] can also have folders in it.
  void restore(
    Map<String, List<PlaylistEntry>> incoming, {
    required bool replace,
    Map<String, String> places = const {},
    List<String>? order,
  }) {
    flush();
    final changed = differing(incoming);
    final here = _names;
    final called = <String, String>{};
    incoming.forEach((name, entries) {
      final p = _sameName(name);
      called[name] = p?.name ?? name;
      if (p == null) {
        _write(_fileFor(name, places[name] ?? ''), entries);
      } else if (changed.contains(p.name)) {
        final list = replace ? <PlaylistEntry>[] : _read(p.file);
        final have = {for (final e in list) composed(e.path)};
        list.addAll(
          replace ? entries : entries.where((e) => have.add(composed(e.path))),
        );
        _write(p.file, list);
      }
    });
    final names = [
      for (final key in order ?? incoming.keys)
        if (key.endsWith('/')) key else ?called[key],
    ];
    final all = {...replace ? names : here, ...replace ? here : names};
    if (!listEquals(all.toList(), here)) _writeOrder(all.toList());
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
    _write(
      named(c.name)?.file ?? _fileFor(c.name, _placeOf(c.file)),
      _read(c.file),
    );
    c.file.deleteSync();
    reload();
  }

  /// Keeps the current order and appends songs only the other version has.
  void resolveMerge(PlaylistConflict c) {
    flush();
    final current = named(c.name);
    if (current == null) return resolveUseOther(c);
    final merged = _read(current.file);
    final have = {for (final e in merged) composed(e.path)};
    merged.addAll(_read(c.file).where((e) => have.add(composed(e.path))));
    _write(current.file, merged);
    c.file.deleteSync();
    reload();
  }

  @override
  void dispose() {
    flush();
    _stopWatching();
    _debounce?.cancel();
    super.dispose();
  }
}
