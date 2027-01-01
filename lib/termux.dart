import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'core/files.dart';
import 'core/importer.dart';

enum TermuxAccess { notInstalled, notAllowed, allowed }

/// Runs yt-dlp and ffmpeg on Android, in the app Termux, which the user installs
/// them in (Termux.kt).
///
/// Termux only tells what a command said once it has ended, and not all of it.
/// So the output goes to files that are read along the way. Those, and the
/// songs, are in a folder on the shared storage, as the two apps can't see each
/// other's own folders.
class Termux {
  static const _channel = MethodChannel('music_player/termux');

  static const _where = 'See Settings > Set up importing.';

  /// What to run in Termux once. It is a single command, because what follows
  /// one that asks something would be taken for the answer. Setting up the
  /// storage may ask, so it is last.
  static const setup =
      'pkg upgrade -y -o Dpkg::Options::=--force-confnew && '
      'pkg install -y python python-pip ffmpeg deno python-brotli '
      'python-pycryptodomex && '
      '$update && '
      'mkdir -p ~/.termux && '
      'echo allow-external-apps=true >> ~/.termux/termux.properties && '
      'termux-reload-settings && termux-setup-storage';

  /// Gets yt-dlp as it is being worked on. Its version only changes with a
  /// release, so without force pip would think that it is there already. The
  /// second part is for what yt-dlp needs, and leaves that alone if it fits.
  static const update =
      'pip install --no-cache-dir --force-reinstall --no-deps $_source && '
      'pip install "yt-dlp[default] @ $_source"';
  static const _source =
      'https://github.com/yt-dlp/yt-dlp/archive/master.tar.gz';

  static final website = Uri.https('f-droid.org', '/packages/com.termux/');

  /// Starts a tool in the background. It gets a process group, so that the
  /// programs it starts can be ended with it. The file with its number is there
  /// once it runs.
  static const _run = r'''
files=$1 tool=$2; shift 2
cd "${files%/*}" && : > "$files.out" || exit 120
command -v "$tool" > /dev/null || exit 127
set -m
"$tool" "$@" < /dev/null > "$files.out" 2> "$files.err" &
echo $! > "$files.pid"
[ -e "$files.stop" ] && kill -- -$!
wait $!''';

  static const _stop = r'''
read -r pid < "$1.pid" && kill -- "-$pid" && sleep 2 && kill -9 -- "-$pid"''';

  /// Where the files go that both apps use. Nothing in it is kept.
  final Directory folder;

  /// How long Termux has to start something.
  final Duration patience;

  final _running = <int, _TermuxProcess>{};

  // Not from 0, as an answer may be for the app before it was restarted.
  int _last = Random().nextInt(1 << 30);

  Termux(String storage, {this.patience = const Duration(seconds: 20)})
    : folder = Directory(joinPath(storage, '.music-player-temp')) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      if (call.method != 'finished') return;
      _running[args['id']]?._finish(
        args['code'] as int,
        args['problem'] as String?,
      );
    });
    try {
      // What was left behind if the app ended during an import.
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    } on FileSystemException {
      // No access yet, or a download that goes on. There is a next time.
    }
  }

  Directory createTemp(String name) =>
      (folder..createSync(recursive: true)).createTempSync(name);

  Future<TermuxAccess> access() async => TermuxAccess.values.byName(
    (await _channel.invokeMethod<String>('access'))!,
  );

  Future<void> requestAccess() => _channel.invokeMethod<void>('requestAccess');

  /// False if it isn't installed.
  Future<bool> open() async =>
      await _channel.invokeMethod<bool>('open') ?? false;

  /// Keeps Android from pausing the app while it is out of sight.
  void keepAwake(bool on) =>
      _channel.invokeMethod<void>('keepAwake', on).ignore();

  Future<void> _send(int id, String script, List<String> args) async {
    final problem = await _channel.invokeMethod<String>('run', {
      'id': id,
      'args': ['-c', script, 'music-player', ...args],
    });
    if (problem != null) throw ImportProblem('$problem $_where');
  }

  /// Takes the place of [Process.start]. Throws an [ImportProblem] that tells
  /// what to do if Termux isn't set up for it.
  Future<Process> start(
    String tool,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) async {
    final id = ++_last;
    final process = _running[id] = _TermuxProcess(
      id,
      joinPath(workingDirectory!, '.termux-$id'),
      onEnd: () => _running.remove(id),
    );
    try {
      await _send(id, _run, [process.files, tool, ...args]);
      await process._started.future.timeout(patience);
    } on TimeoutException {
      stop(id);
      throw const ImportProblem(
        'Termux doesn\'t answer. Open it once, and then try again. $_where',
      );
    } catch (_) {
      process._finish(-1);
      rethrow;
    }
    if (process._ran) return process;
    final problem = process._problem ?? '';
    throw ImportProblem(
      '${problem.contains('allow-external-apps')
          ? 'Termux doesn\'t accept commands from other apps yet.'
          : problem.isNotEmpty
          ? 'Termux couldn\'t start $tool: $problem'
          : process._code == 127
          ? '$tool isn\'t installed in Termux.'
          : process._code == 120
          ? 'Termux has no access to your files yet.'
          : 'Termux couldn\'t start $tool.'} $_where',
    );
  }

  /// [id] is the [Process.pid] of what [start] gave.
  void stop(int id) {
    final process = _running[id];
    if (process == null) return;
    try {
      File('${process.files}.stop').createSync(); // In case it only starts now.
    } on FileSystemException {
      // The folder is gone, and nothing can start without it.
    }
    _send(++_last, _stop, [process.files]).ignore();
    // Termux may have been closed.
    Timer(const Duration(seconds: 5), () => process._finish(-1));
  }

  /// Tries everything that an import needs, and gives the version of yt-dlp.
  /// Throws an [ImportProblem] if something is missing.
  Future<String> check() async {
    Directory? temp;
    try {
      temp = createTemp('check');
      final p = await start('sh', [
        '-c',
        'for t in yt-dlp ffmpeg deno; do '
            r'command -v $t > /dev/null || { echo $t; no=1; }; done; '
            r'[ $no ] && exit 1; yt-dlp --version || exit 2',
      ], workingDirectory: temp.path);
      final said = systemEncoding.decoder.bind(p.stdout).join();
      final errors = systemEncoding.decoder.bind(p.stderr).join();
      final code = await p.exitCode, lines = (await said).trim().split('\n');
      if (code == 0) return lines.last;
      if (code == 1) {
        throw ImportProblem(
          'Not installed in Termux yet: ${lines.join(', ')}.',
        );
      }
      throw ImportProblem(
        'yt-dlp doesn\'t work in Termux: '
        '${(await errors).trim().split('\n').last}',
      );
    } on FileSystemException catch (e) {
      throw ImportProblem(
        'Couldn\'t use ${folder.path}: ${e.osError?.message ?? e.message}',
      );
    } finally {
      try {
        temp?.deleteSync(recursive: true);
      } on FileSystemException {
        // Goes when the app starts again.
      }
    }
  }
}

class _TermuxProcess implements Process {
  /// Not the system's number, but one of [Termux].
  @override
  final int pid;

  /// What the names of its files start with.
  final String files;
  final void Function() onEnd;

  final _out = StreamController<List<int>>(),
      _err = StreamController<List<int>>();
  final _exit = Completer<int>();

  /// Done once the tool runs, or it is clear that it won't.
  final _started = Completer<void>();
  bool _ran = false;
  int? _code;
  String? _problem;
  final _read = <String, int>{};
  late final Timer _timer;

  _TermuxProcess(this.pid, this.files, {required this.onEnd}) {
    _timer = Timer.periodic(const Duration(milliseconds: 150), (_) => _look());
  }

  void _look() {
    if (!_ran && File('$files.pid').existsSync()) {
      _ran = true;
      if (!_started.isCompleted) _started.complete();
    }
    if (!_ran) return;
    _follow('$files.out', _out);
    _follow('$files.err', _err);
  }

  /// Passes on what is new in a file.
  void _follow(String path, StreamController<List<int>> to) {
    try {
      final file = File(path).openSync();
      try {
        final from = _read[path] ?? 0;
        file.setPositionSync(from);
        for (;;) {
          final bytes = file.readSync(1 << 16);
          if (bytes.isEmpty) break;
          _read[path] = (_read[path] ?? 0) + bytes.length;
          to.add(bytes);
        }
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      // Not there yet, or not anymore.
    }
  }

  void _finish(int code, [String? problem]) {
    if (_code != null) return;
    _code = code;
    _problem = problem;
    _timer.cancel();
    _look();
    // Such as when the user closes Termux. It looks like an error of yt-dlp, so
    // that it is shown.
    if (_ran && problem != null) {
      _err.add(systemEncoding.encode('\nERROR: Termux: $problem\n'));
    }
    _out.close();
    _err.close();
    _exit.complete(code);
    if (!_started.isCompleted) _started.complete();
    onEnd();
  }

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
