import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/youtube_search.dart';

import 'fake_youtube.dart';

void main() {
  late List<List<String>> calls;
  var kills = 0;
  YoutubeSearch search([FakeProcess Function()? answer]) => YoutubeSearch(
    startProcess: (tool, args, {workingDirectory}) async {
      calls.add([tool, ...args]);
      return answer?.call() ??
          await fakeYoutube(tool, args, workingDirectory: workingDirectory);
    },
    killProcess: (_) => kills++,
  );
  setUp(() {
    calls = [];
    kills = 0;
  });

  test('finds videos', () async {
    final found = await search().run('a: song & more', music: false);
    expect(found.first.id, 'result00001');
    expect(found.first.title, 'Café del Mar (Official Video)');
    expect((found.first.by, found.first.durationMs), ('Björk', 251000));
    // Neither the channel nor the live stream.
    expect(found, hasLength(3));
    // One request for a list, without a look at each video.
    expect(calls, hasLength(1));
    expect(calls.single, contains('--flat-playlist'));
    expect(calls.single.last, 'ytsearch10:a: song & more');
  });

  test('finds songs, with what only YouTube\'s own answer tells', () async {
    final found = await search().run('a: song & #1', music: true);
    expect(calls, hasLength(1));
    final link = Uri.parse(calls.single.last);
    expect((link.host, link.fragment), ('music.youtube.com', 'songs'));
    expect(link.queryParameters, {'q': 'a: song & #1'});
    final first = found.first;
    expect(
      (first.title, first.by, first.album, first.durationMs),
      ('Café del Mar', 'Björk & Friends', 'Late Nights', 245000),
    );
    // This one has no details, but can be chosen all the same.
    expect((found.last.title, found.last.durationMs), ('Unknown length', 0));
  });

  test('explains what went wrong', () async {
    Future<String> problem(FakeProcess Function() answer) async {
      try {
        await search(answer).run('x', music: false);
      } on ImportProblem catch (e) {
        return e.message;
      }
      return '';
    }

    expect(
      await problem(() => FakeProcess('', 'ERROR: Sign in to confirm')),
      'Sign in to confirm',
    );
    expect(await problem(() => FakeProcess('', 'oops')), 'The search failed.');
    expect(await problem(() => FakeProcess('huh', '')), contains('be read'));
    expect(
      await problem(() => throw const ProcessException('yt-dlp', [])),
      contains('PATH'),
    );
    expect(
      await search(() => FakeProcess(jsonEncode({'entries': []}), ''))
          .run('x', music: false),
      isEmpty,
    );
  });

  test('can be cancelled', () async {
    final s = search();
    final result = s.run('x', music: false);
    s.cancel();
    expect(await result, isEmpty);
    expect(kills, 1);
  });
}
