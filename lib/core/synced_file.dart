import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'playlists.dart' show decodeM3u;

/// Folder in the music folder for what isn't a song or a playlist but should
/// still sync between devices.
const configFolder = 'Config';

/// A small text file in [configFolder], followed as it changes on disk.
abstract class SyncedFile extends ChangeNotifier {
  /// Without the ".txt".
  final String name;
  SyncedFile(this.name);

  Directory? _dir;
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  File get _file => File(joinPath(_dir!.path, '$name.txt'));

  /// Called with what is in the file, whenever that may have changed.
  @protected
  void show(List<String> lines);

  /// Adds to [lines] what only another device's version, [other], has.
  /// Returns false if there was nothing.
  @protected
  bool merge(List<String> lines, List<String> other);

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
      // Not supported here; it still reloads when the app is reopened.
    }
  }

  void reload() {
    final dir = _dir;
    if (dir == null) return;
    try {
      final lines = read();
      // If two devices changed it before they synced, combine them.
      final conflict = RegExp(
        '[/\\\\]${RegExp.escape(name)}\\.sync-conflict-[^/\\\\]*\\.txt\$',
      );
      final others = [
        if (dir.existsSync())
          for (final f in dir.listSync().whereType<File>())
            if (conflict.hasMatch(f.path)) f,
      ];
      var changed = false;
      for (final f in others) {
        if (merge(lines, _lines(f))) changed = true;
      }
      if (changed) write(lines);
      for (final f in others) {
        f.deleteSync();
      }
      show(lines);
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

  /// Edits start from what is on disk, as it may just have been synced.
  @protected
  List<String> read() => _file.existsSync() ? _lines(_file) : [];

  @protected
  void write(List<String> lines) =>
      writeAtomically(_file, lines.map((l) => '$l\n').join());

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
