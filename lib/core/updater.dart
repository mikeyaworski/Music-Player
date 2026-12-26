import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'files.dart';
import 'zip.dart';

enum UpdateStage {
  /// Up to date, as far as is known.
  none,

  /// There is a newer version, if the user wants it.
  available,
  downloading,

  /// The newer version is in place and runs from the next start on.
  installed,
}

/// Looks for a newer release on GitHub. This is the only thing in the app that
/// goes online by itself, and it sends nothing but the request. Downloading and
/// installing wait for the user.
class Updater extends ChangeNotifier {
  // Another one can be set when building, for tests.
  static const _feed = String.fromEnvironment(
    'UPDATE_FEED',
    defaultValue: 'https://api.github.com/repos/mikeyaworski/Music-Player/releases/latest',
  );

  final String version;
  final Uri feed;

  /// The release's file for this system.
  final String asset;
  final Directory _folder;

  /// Puts the downloaded version in place. False if the user said no.
  final Future<bool> Function(File download) install;

  UpdateStage stage = UpdateStage.none;

  /// The newer version, unless [stage] is none.
  String latest = '';

  /// The web page of the newer version, and the file that [update] downloads.
  Uri? page, download;
  double progress = 0;
  bool checking = false;
  _Release? _release;
  Timer? _timer;

  Updater({
    required this.version,
    required this.asset,
    required String dataDir,
    required this.install,
    Uri? feed,
  }) : feed = feed ?? Uri.parse(_feed),
       _folder = Directory(joinPath(dataDir, 'update'));

  /// Checks now and twice a day, or stops doing so.
  void setAutomatic(bool on) {
    _timer?.cancel();
    _timer = null;
    if (!on) return;
    _timer = Timer.periodic(const Duration(hours: 12), (_) => check());
    check();
  }

  /// Only looks. Returns what went wrong, if anything.
  Future<String?> check() async {
    if (checking ||
        stage == UpdateStage.downloading ||
        stage == UpdateStage.installed) {
      return null;
    }
    checking = true;
    notifyListeners();
    try {
      return await _explain(() async {
        final r = await _latest();
        final newer = r != null && isNewer(r.version, version);
        _release = newer ? r : null;
        latest = newer ? r.version : '';
        page = newer ? r.page : null;
        download = newer ? r.url : null;
        stage = newer ? UpdateStage.available : UpdateStage.none;
      });
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Downloads and installs the version that [check] found, once the user
  /// wants it. Returns what went wrong, if anything.
  Future<String?> update() async {
    if (stage != UpdateStage.available || checking) return null;
    stage = UpdateStage.downloading;
    progress = 0;
    notifyListeners();
    var done = false;
    try {
      return await _explain(
        () async => done = await install(await _download()),
      );
    } finally {
      stage = done ? UpdateStage.installed : UpdateStage.available;
      if (done) cleanUp();
      notifyListeners();
    }
  }

  Future<String?> _explain(Future<void> Function() work) async {
    try {
      await work();
      return null;
    } on UpdateException catch (e) {
      return e.message;
    } on FormatException {
      return 'The update is damaged. Try again later.';
    } on FileSystemException catch (e) {
      return 'Couldn\'t save the update: ${e.osError?.message ?? e.message}';
    } on IOException {
      return 'Couldn\'t reach GitHub.';
    } on TimeoutException {
      return 'Couldn\'t reach GitHub.';
    }
  }

  static const _patience = Duration(seconds: 30);

  Future<HttpClientResponse> _get(HttpClient client, Uri url) async {
    client
      ..userAgent = 'music-player'
      ..connectionTimeout = _patience;
    final request = await client.getUrl(url).timeout(_patience);
    final response = await request.close().timeout(_patience);
    if (response.statusCode != 200) {
      throw UpdateException('GitHub answered with ${response.statusCode}.');
    }
    return response;
  }

  bool _isOurs(Uri uri) =>
      uri.hasAuthority &&
      (uri.origin == 'https://github.com' || uri.origin == feed.origin);

  Future<_Release?> _latest() async {
    final client = HttpClient();
    try {
      final response = await _get(client, feed);
      final text = await utf8.decodeStream(response).timeout(_patience);
      final j = jsonDecode(text);
      if (j case {'tag_name': final String tag, 'assets': final List assets}) {
        for (final a in assets) {
          if (a
              case {
                'name': final String name,
                'size': final int size,
                'browser_download_url': final String url,
              }
              when name == asset) {
            final uri = Uri.parse(url);
            final page = Uri.parse('${j['html_url'] ?? ''}');
            // Nothing but the project's own files.
            if (!_isOurs(uri)) throw const FormatException();
            return _Release(
              tag.replaceFirst('v', ''),
              uri,
              size,
              _isOurs(page) ? page : null,
            );
          }
        }
      }
      return null; // Not made for this system.
    } finally {
      client.close(force: true);
    }
  }

  Future<File> _download() async {
    final r = _release!;
    final client = HttpClient();
    final file = File(joinPath(_folder.path, asset));
    try {
      _folder.createSync(recursive: true);
      final response = await _get(client, r.url);
      final out = file.openSync(mode: FileMode.writeOnly);
      var got = 0;
      try {
        await for (final chunk in response.timeout(_patience)) {
          got += chunk.length;
          if (got > r.size) throw const FormatException();
          out.writeFromSync(chunk);
          final now = got / r.size;
          if (now - progress < 0.01) continue;
          progress = now;
          notifyListeners();
        }
        out.flushSync();
      } finally {
        out.closeSync();
      }
      if (got != r.size) throw const FormatException();
      return file;
    } finally {
      client.close(force: true);
    }
  }

  /// Removes the download, also one left by an earlier run.
  void cleanUp() {
    try {
      if (_folder.existsSync()) _folder.deleteSync(recursive: true);
    } on FileSystemException {
      // It will be overwritten by the next update.
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);
}

class _Release {
  final String version;
  final Uri url;
  final int size;
  final Uri? page;
  _Release(this.version, this.url, this.size, this.page);
}

/// Compares versions such as 1.10.0 and 1.9.2.
bool isNewer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final m = i < x.length ? x[i] : 0, n = i < y.length ? y[i] : 0;
    if (m != n) return m > n;
  }
  return false;
}

// ------------------------------------------------------------------- Windows

/// What the app's folder can't do without.
const _needed = ['music_player.exe', 'flutter_windows.dll', 'data/app.so'];
final _leftover = RegExp(r'\.(new|old-\d+)$');

/// Puts the app in [zip] in the place of the one in [app], which may be
/// running: Windows lets files in use be renamed, though not replaced.
Future<void> installZip(File zip, String app) =>
    Isolate.run(() => _install(zip, app));

void _install(File zip, String app) {
  final files = <String, Uint8List>{};
  readZip(zip.readAsBytesSync(), limit: 512 << 20).forEach((path, data) {
    // Everything is in one folder.
    final name = path.substring(path.indexOf('/') + 1);
    if (name.contains(':') || name.split('/').any((p) => p == '..')) {
      throw const FormatException();
    }
    files[name] = data;
  });
  if (!_needed.every(files.containsKey)) throw const FormatException();

  final changed = <String>[];
  final moved = <(String, String)>[]; // From, to.
  void move(String from, String to) {
    File(from).renameSync(to);
    moved.add((from, to));
  }

  try {
    files.forEach((name, data) {
      final path = joinPath(app, name), old = File(path);
      if (old.existsSync() && listEquals(old.readAsBytesSync(), data)) return;
      File('$path.new')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(data, flush: true);
      changed.add(path);
    });
    final aside = '.old-${DateTime.now().millisecondsSinceEpoch}';
    for (final path in changed) {
      if (File(path).existsSync()) move(path, '$path$aside');
      move('$path.new', path);
    }
  } catch (_) {
    // All or nothing: a mix of two versions might not start.
    for (final (from, to) in moved.reversed) {
      File(to).renameSync(from);
    }
    removeLeftovers(app);
    rethrow;
  }
}

/// Deletes what an update left in the app's folder, once nothing uses it. True
/// if there was anything, so if the app was just updated.
bool removeLeftovers(String app) {
  var any = false;
  try {
    for (final f in Directory(app).listSync(recursive: true)) {
      if (f is! File || !_leftover.hasMatch(f.path)) continue;
      any = true;
      try {
        f.deleteSync();
      } on FileSystemException {
        // Still in use; next time.
      }
    }
  } on FileSystemException {
    // Not worth a message.
  }
  return any;
}
