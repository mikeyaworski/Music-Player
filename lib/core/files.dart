import 'dart:io';

String joinPath(String root, String relative) {
  final r = root.replaceAll('\\', '/');
  return r.endsWith('/') ? '$r$relative' : '$r/$relative';
}

/// Writes through a temporary file, so a crash or a sync running at the same
/// moment never sees a half-written file. Syncthing ignores the temporary
/// name because of its ".syncthing." prefix.
void writeAtomically(File file, String contents) {
  file.parent.createSync(recursive: true);
  final name = file.uri.pathSegments.last;
  final tmp = File('${file.parent.path}/.syncthing.player-$name.tmp');
  tmp.writeAsStringSync(contents, flush: true);
  try {
    tmp.renameSync(file.path);
  } on FileSystemException {
    try {
      tmp.deleteSync();
    } on FileSystemException {
      // Nothing more to clean up; report the original failure.
    }
    rethrow;
  }
}
