import 'dart:io';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// [s] with every accent as part of its letter. Macs, and Syncthing on them,
/// have file names in which "ú" is a "u" and an accent after it, which looks the
/// same but isn't equal.
String composed(String s) =>
    // Nothing before the first combining accent can be written in two ways.
    s.codeUnits.every((c) => c < 0x300) ? s : unorm.nfc(s);

/// The same for all ways to write the path of one file, on any system. Android
/// tells upper from lower case, but Windows and macOS usually don't.
String pathKey(String path) => composed(path).toLowerCase();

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
