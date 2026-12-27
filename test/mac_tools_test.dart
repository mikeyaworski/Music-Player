import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/mac_tools.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('music_player/tools');
  final calls = <MethodCall>[];
  var found = true;

  /// What Services.swift would call.
  Future<void> tell(String method, Map<String, Object> args) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );

  Future<void> say(int id, String text, {bool isError = false}) =>
      tell('output', {'id': id, 'data': utf8.encode(text), 'isError': isError});

  setUp(() {
    calls.clear();
    found = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'start') return null;
      // Before the answer to "start", as may happen.
      await say((call.arguments as Map)['id'] as int, 'early ');
      return found;
    });
  });

  test('passes on output and exit codes of several runs', () async {
    final tools = MacTools();
    final a = await tools.start('yt-dlp', ['-x'], workingDirectory: '/a');
    final b = await tools.start('ffmpeg', [], workingDirectory: '/b');
    expect(calls.first.arguments, {
      'id': a.pid,
      'tool': 'yt-dlp',
      'args': ['-x'],
      'directory': '/a',
    });
    await say(a.pid, 'one');
    await say(b.pid, 'two');
    await say(a.pid, 'oops', isError: true);
    await tell('finished', {'id': a.pid, 'code': 3});
    await tell('finished', {'id': b.pid, 'code': 0});
    expect(await a.stdout.transform(utf8.decoder).join(), 'early one');
    expect(await a.stderr.transform(utf8.decoder).join(), 'oops');
    expect(await a.exitCode, 3);
    expect(await b.stdout.transform(utf8.decoder).join(), 'early two');
    expect(await b.exitCode, 0);

    tools.stop(b.pid);
    expect(calls.last.method, 'stop');
    expect(calls.last.arguments, b.pid);
  });

  test('says when a tool is missing in the way of Process.start', () async {
    found = false;
    await expectLater(
      MacTools().start('yt-dlp', [], workingDirectory: '/a'),
      throwsA(isA<ProcessException>()),
    );
  });
}
