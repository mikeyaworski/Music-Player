@TestOn('!windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/termux.dart';

/// Runs the commands in the bash of this computer, in the way of Termux.
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('music_player/termux');
  late Directory dir, tools;
  late Termux termux;
  final calls = <MethodCall>[];

  /// What Termux says instead of running anything.
  String? refusal;
  var answers = true;

  Future<void> finished(int id, int code, String? problem) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('finished', {'id': id, 'code': code, 'problem': problem}),
        ),
        (_) {},
      );

  void tool(String name, String script) {
    final f = File('${tools.path}/$name')
      ..writeAsStringSync('#!/bin/sh\n$script\n');
    Process.runSync('chmod', ['+x', f.path]);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('termux');
    tools = Directory('${dir.path}/bin')..createSync();
    calls.clear();
    refusal = null;
    answers = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'run' || !answers) return null;
      final args = call.arguments as Map, id = args['id'] as int;
      if (refusal != null) {
        finished(id, -1, refusal);
        return null;
      }
      Process.run(
        '/bin/bash',
        [for (final a in args['args'] as List) '$a'],
        environment: {'PATH': '${tools.path}:/usr/bin:/bin'},
        includeParentEnvironment: false,
      ).then((r) => finished(id, r.exitCode, null));
      return null;
    });
    termux = Termux(dir.path, patience: const Duration(seconds: 2));
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<Process> start(String tool, [List<String> args = const []]) => termux
      .start(tool, args, workingDirectory: termux.createTemp('test').path);

  Matcher problem(String text) => throwsA(
    isA<ImportProblem>().having((p) => p.message, 'message', contains(text)),
  );

  test('passes on arguments, output and the exit code', () async {
    tool('yt-dlp', r'''
pwd; for a in "$@"; do echo "<$a>"; done; echo oops >&2; printf 'é'; exit 3''');
    final p = await start('yt-dlp', ['-x', 'it\'s "a" \$b', '', '*', 'a\nb']);
    final out = p.stdout.transform(utf8.decoder).join();
    final err = p.stderr.transform(utf8.decoder).join();
    expect(await p.exitCode, 3);
    final lines = (await out).split('\n');
    expect(lines.first, startsWith('${termux.folder.path}/test'));
    expect(
      lines.skip(1).join('\n'),
      '<-x>\n<it\'s "a" \$b>\n<>\n<*>\n<a\nb>\né',
    );
    expect(await err, 'oops\n');
  });

  test('gives output while the tool still runs, also much of it', () async {
    tool(
      'yt-dlp',
      'echo first; while [ ! -e go ]; do sleep 0.05; done; '
          'head -c 3000000 /dev/zero',
    );
    final temp = termux.createTemp('test');
    final p = await termux.start('yt-dlp', [], workingDirectory: temp.path);
    var size = 0;
    await for (final bytes in p.stdout) {
      if (size == 0) File('${temp.path}/go').createSync();
      size += bytes.length;
    }
    expect(size, 3000006);
    expect(await p.exitCode, 0);
  });

  test('stops a tool and what it started', () async {
    tool('yt-dlp', 'sleep 61 & echo \$!; wait');
    final p = await start('yt-dlp');
    final lines = StreamIterator(
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    await lines.moveNext();
    final child = lines.current;
    expect(Process.runSync('kill', ['-0', child]).exitCode, 0);
    termux.stop(p.pid);
    expect(await p.exitCode, 143);
    // Ended, though it may still be listed until somebody asks how it went.
    final state = File('/proc/$child/stat');
    expect(
      !state.existsSync() || state.readAsStringSync().contains(') Z '),
      isTrue,
    );
  });

  test('stops also if Termux is gone', () async {
    tool('yt-dlp', 'sleep 8');
    final p = await start('yt-dlp');
    answers = false;
    termux.stop(p.pid);
    expect(await p.exitCode, -1);
  });

  test('tells what is missing', () async {
    await expectLater(start('yt-dlp'), problem('isn\'t installed in Termux'));
    refusal = 'RunCommandService requires `allow-external-apps` property';
    await expectLater(start('yt-dlp'), problem('doesn\'t accept commands'));
    refusal = 'Something else';
    await expectLater(start('yt-dlp'), problem('Something else'));
    refusal = null;
    await expectLater(
      termux.start('sh', [], workingDirectory: '${dir.path}/none'),
      problem('no access to your files'),
    );
    answers = false;
    await expectLater(start('yt-dlp'), problem('doesn\'t answer'));
  });

  test('shows that Termux was closed as an error of the tool', () async {
    tool('yt-dlp', 'sleep 1');
    final p = await start('yt-dlp');
    await finished(p.pid, -1, 'Killed');
    final errors = await p.stderr.transform(utf8.decoder).join();
    expect(ytDlpProblem(errors, otherwise: ''), 'Termux: Killed');
  });

  test('checks the setup', () async {
    await expectLater(
      termux.check(),
      problem('Not installed in Termux yet: yt-dlp, '),
    );
    tool('ffmpeg', '');
    tool('deno', '');
    tool('yt-dlp', 'echo "No module named yt_dlp" >&2; exit 1');
    await expectLater(termux.check(), problem('No module named yt_dlp'));
    tool('yt-dlp', 'echo 2027.01.01');
    expect(await termux.check(), '2027.01.01');
    expect(termux.folder.listSync(), isEmpty);
  });

  test('removes what an earlier import left behind', () {
    termux.createTemp('left');
    Termux(dir.path);
    expect(termux.folder.existsSync(), isFalse);
  });

  test('imports a song with it', () async {
    tool('ffmpeg', r'''
[ "$1" = -version ] && { echo fake; exit; }
while [ "$1" != -i ]; do shift; done; from=$2
for to; do :; done; cp "$from" "$to"''');
    tool(
      'yt-dlp',
      '''
[ "\$1" = --version ] && { echo fake; exit; }
echo ' 50.0% of 1MiB'
cp ${Directory.current.path}/test/fixtures/a.m4a abcdefghijk.m4a
echo '{"id": "abcdefghijk", "title": "Artist - Song"}' > abcdefghijk.info.json''',
    );
    final music = Directory('${dir.path}/music')..createSync();
    final job = YoutubeImport()
      ..startProcess = termux.start
      ..killProcess = termux.stop
      ..createTemp = termux.createTemp;
    final ok = await job.run('https://youtu.be/abcdefghijk', music.path, {});
    expect((ok, job.problem, job.added), (true, null, 1));
    expect(job.log, contains(' 50.0% of 1MiB'));
    expect(
      music.listSync().single.path,
      endsWith('Artist - Song [abcdefghijk].m4a'),
    );
    expect(termux.folder.listSync(), isEmpty);
  });
}
