import 'dart:io';

String joinPath(String root, String relative) {
  final r = root.replaceAll('\\', '/');
  return r.endsWith('/') ? '$r$relative' : '$r/$relative';
}

/// Where to write a new version of [file]. Syncthing ignores the name because
/// of its ".syncthing." prefix.
File temporaryFor(File file) {
  final name = file.uri.pathSegments.last;
  return File('${file.parent.path}/.syncthing.player-$name.tmp');
}

/// Puts [tmp] in the place of [file], even while [file] is being played.
void replaceFile(File tmp, File file) {
  try {
    tmp.renameSync(file.path);
  } on FileSystemException {
    if (!Platform.isWindows) rethrow;
    // Windows doesn't replace a file in use, but does let it be renamed.
    final aside = File('${tmp.path}.old');
    final path = file.path;
    file.renameSync(aside.path);
    try {
      tmp.renameSync(path);
    } on FileSystemException {
      aside.renameSync(path);
      rethrow;
    }
    try {
      aside.deleteSync(); // Gone once the player lets go of it.
    } on FileSystemException {
      // Hidden from the library and from Syncthing.
    }
  }
}

/// Writes through a temporary file, so a crash or a sync running at the same
/// moment never sees a half-written file.
void writeAtomically(File file, String contents) {
  file.parent.createSync(recursive: true);
  final tmp = temporaryFor(file);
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
