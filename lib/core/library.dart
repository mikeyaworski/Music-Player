import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'song.dart';
import 'tags.dart';

const playlistFolder = 'Playlists';

class ScanResult {
  final List<Song> songs;
  final int added, updated, removed;

  /// Files or folders that could not be read.
  final List<String> problems;
  ScanResult(this.songs, this.added, this.updated, this.removed, this.problems);
}

/// The song index: kept in memory, cached in one file private to this device.
/// It holds nothing that can't be rebuilt from the music folder.
class Library extends ChangeNotifier {
  final File _cache;
  Library(String dataDir) : _cache = File(joinPath(dataDir, 'index.json'));

  String? root;
  List<Song> songs = const [];
  Map<String, Song> _byPath = const {};
  Map<String, Song> _byLowerPath = const {};
  bool scanning = false;
  int scanned = 0, total = 0;

  /// Finds a song by relative path, tolerating upper/lower case differences
  /// because Android is case-sensitive while Windows and macOS usually aren't.
  Song? find(String path) => _byPath[path] ?? _byLowerPath[path.toLowerCase()];

  String absolute(Song song) => joinPath(root!, song.path);

  void _set(List<Song> list) {
    songs = list;
    _byPath = {for (final s in list) s.path: s};
    _byLowerPath = {for (final s in list) s.path.toLowerCase(): s};
  }

  /// Opens [folder], showing the cached index if it belongs to that folder.
  void open(String folder) {
    root = folder;
    _set(const []);
    try {
      final j = jsonDecode(_cache.readAsStringSync()) as Map<String, dynamic>;
      if (j['version'] == 1 && j['root'] == folder) {
        _set([
          for (final s in j['songs'] as List) Song.fromJson(s as List<dynamic>),
        ]);
      }
    } catch (_) {
      // Missing or damaged cache: the next scan rebuilds it.
    }
    notifyListeners();
  }

  /// Brings the index in line with the disk. Unchanged files are skipped
  /// unless [force] is set, which rereads the tags of every file.
  Future<ScanResult?> refresh({bool force = false}) async {
    final folder = root;
    if (folder == null || scanning) return null;
    scanning = true;
    scanned = total = 0;
    notifyListeners();
    final progress = ReceivePort();
    progress.listen((m) {
      final (a, b) = m as (int, int);
      scanned = a;
      total = b;
      notifyListeners();
    });
    try {
      final result = await _scanInBackground(
        folder,
        force ? const [] : songs,
        songs,
        progress.sendPort,
      );
      if (root != folder) return null; // The folder was changed meanwhile.
      _set(result.songs);
      writeAtomically(
        _cache,
        jsonEncode({
          'version': 1,
          'root': folder,
          'songs': [for (final s in songs) s.toJson()],
        }),
      );
      return result;
    } finally {
      progress.close();
      scanning = false;
      notifyListeners();
    }
  }
}

// Top level so the isolate captures only these arguments.
Future<ScanResult> _scanInBackground(
  String root,
  List<Song> reusable,
  List<Song> previous,
  SendPort progress,
) => Isolate.run(
  () => scanFolder(
    root,
    reusable: reusable,
    previous: previous,
    onProgress: (a, b) => progress.send((a, b)),
  ),
);

/// Walks [root] and reads the tags of every new or changed audio file.
/// Throws if [root] itself can't be listed, so an unplugged drive never looks
/// like an empty library.
ScanResult scanFolder(
  String root, {
  List<Song> reusable = const [],
  List<Song> previous = const [],
  void Function(int done, int total)? onProgress,
}) {
  final files = <(String, File)>[];
  final problems = <String>[];

  void walk(Directory dir, String prefix) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      if (prefix.isEmpty) rethrow;
      problems.add(prefix);
      return;
    }
    for (final e in entries) {
      final name = e.path.replaceAll('\\', '/').split('/').last;
      // Skips Syncthing's own .stfolder and .stversions, among others.
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        walk(e, '$prefix$name/');
      } else if (e is File &&
          !name.contains('.sync-conflict-') &&
          audioExtensions.contains(name.split('.').last.toLowerCase())) {
        files.add(('$prefix$name', e));
      }
    }
  }

  walk(Directory(root), '');
  files.sort((a, b) => a.$1.compareTo(b.$1));

  final cached = {for (final s in reusable) s.path: s};
  final before = {for (final s in previous) s.path: s};
  final songs = <Song>[];
  var added = 0, updated = 0;
  final watch = Stopwatch()..start();
  for (var i = 0; i < files.length; i++) {
    final (path, file) = files[i];
    try {
      final stat = file.statSync();
      final modified = stat.modified.millisecondsSinceEpoch;
      final old = cached[path];
      if (old != null && old.size == stat.size && old.modifiedMs == modified) {
        songs.add(old);
      } else {
        final t = readTags(file);
        final song = Song(
          path: path,
          title: t.title.isEmpty ? baseTitle(path) : t.title,
          artist: t.artist,
          album: t.album,
          track: t.track,
          disc: t.disc,
          durationMs: t.durationMs,
          size: stat.size,
          modifiedMs: modified,
        );
        songs.add(song);
        final prior = before[path];
        if (prior == null) {
          added++;
        } else if (!listEquals(prior.toJson(), song.toJson())) {
          updated++;
        }
      }
    } on FileSystemException {
      problems.add(path);
      final prior = before[path];
      if (prior != null) songs.add(prior); // Still there, just locked.
    }
    if (watch.elapsedMilliseconds > 100 || i == files.length - 1) {
      watch.reset();
      onProgress?.call(i + 1, files.length);
    }
  }
  final now = {for (final s in songs) s.path};
  final removed = before.keys.where((p) => !now.contains(p)).length;
  return ScanResult(songs, added, updated, removed, problems);
}
