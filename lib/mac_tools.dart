import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Runs yt-dlp and ffmpeg on macOS, where the sandbox keeps the app from starting
/// them itself (ToolRun.swift).
class MacTools {
  static const _channel = MethodChannel('music_player/tools');
  final _running = <int, _MacProcess>{};
  int _last = 0;

  MacTools() {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      final process = _running[args['id']];
      if (process == null) return;
      switch (call.method) {
        case 'output':
          (args['isError'] as bool ? process._err : process._out).add(
            args['data'] as Uint8List,
          );
        case 'finished':
          _running.remove(args['id']);
          process._finish(args['code'] as int);
      }
    });
  }

  /// Takes the place of [Process.start], for just these two programs. They see
  /// the files in [workingDirectory], and what they make ends up there.
  Future<Process> start(
    String tool,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
    bool runInShell = false,
    ProcessStartMode mode = ProcessStartMode.normal,
  }) async {
    // Known before it starts, as output may come first.
    final process = _running[++_last] = _MacProcess(_last);
    final found = await _channel.invokeMethod<bool>('start', {
      'id': process.pid,
      'tool': tool,
      'args': args,
      'directory': workingDirectory!,
    });
    if (found != true) {
      _running.remove(process.pid);
      throw ProcessException(tool, args, 'Not found');
    }
    return process;
  }

  /// [id] is the [Process.pid] of what [start] gave.
  void stop(int id) => _channel.invokeMethod<void>('stop', id).ignore();
}

class _MacProcess implements Process {
  /// Not the system's number, but one of [MacTools].
  @override
  final int pid;
  _MacProcess(this.pid);

  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _code = Completer<int>();

  void _finish(int code) {
    _out.close();
    _err.close();
    _code.complete(code);
  }

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  Future<int> get exitCode => _code.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
