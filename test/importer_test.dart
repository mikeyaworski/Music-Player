import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/tags.dart';

void main() {
  test('accepts YouTube playlist links only', () {
    const clean = 'https://www.youtube.com/playlist?list=PLabc_-9';
    for (final ok in [
      'https://www.youtube.com/playlist?list=PLabc_-9',
      ' https://music.youtube.com/playlist?list=PLabc_-9&si=x ',
      'https://youtu.be/dQw4w9WgXcQ?list=PLabc_-9',
      'https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PLabc_-9&index=2',
    ]) {
      expect(youtubePlaylistUrl(ok), clean);
    }
    for (final bad in [
      '', 'hello', 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', //
      'https://evilyoutube.com/playlist?list=PLabc',
      'https://www.youtube.com/playlist?list=a%20--exec',
      'https://open.spotify.com/playlist/37i9dQ',
    ]) {
      expect(
        () => youtubePlaylistUrl(bad),
        throwsA(isA<ImportProblem>()),
        reason: bad,
      );
    }
  });

  test('finds the video ID in file names', () {
    expect(youtubeIdOf('x/A - B [dQw4w9WgXcQ].m4a'), 'dQw4w9WgXcQ');
    expect(youtubeIdOf('A - B (remix) [short].m4a'), isNull);
  });

  group('names and tags', () {
    VideoTags t(Map<String, Object?> info) =>
        VideoTags({'id': 'dQw4w9WgXcQ', ...info});
    test('prefer real song details', () {
      final v = t({
        'track': 'Blue', 'artists': ['Eiffel 65', 'Gabry'], //
        'album': 'Europop', 'release_year': 1999, 'title': 'whatever',
      });
      expect(v.fileName, 'Eiffel 65, Gabry - Blue [dQw4w9WgXcQ].m4a');
      expect(v.ffmpegArgs, containsAllInOrder(['album=Europop', 'date=1999']));
    });
    test('fall back to the video title', () {
      final v = t({'title': 'AC/DC – T.N.T. (Live)  [Official HD Video]'});
      expect((v.artist, v.title), ('AC/DC', 'T.N.T. (Live)'));
      expect(v.fileName, 'AC, DC - T.N.T. (Live) [dQw4w9WgXcQ].m4a');
      expect(t({'title': 'Jay-Z interview'}).artist, '');
      expect(t({'title': 'Song', 'channel': 'Muse - Topic'}).artist, 'Muse');
    });
    test('keep what tells versions apart', () {
      for (final (from, to) in [
        ('Song (Official Music Video)', 'Song'),
        ('Song [Lyrics]', 'Song'),
        ('Song (Official Audio) (Remastered 2011)', 'Song (Remastered 2011)'),
        (
          'Song (Acoustic Video Game Remix)',
          'Song (Acoustic Video Game Remix)',
        ),
        ('(Audio)', '(Audio)'),
      ]) {
        expect(VideoTags.cleanTitle(from), to);
      }
    });
    test('are valid file names everywhere', () {
      final v = t({'title': '..."What?": <a> \\ b* | c'});
      expect(v.fileName, isNot(matches(RegExp(r'[<>:"/\\|?*]'))));
      expect(v.fileName, isNot(startsWith('.')));
      expect(t({'title': '???'}).fileName, 'Untitled [dQw4w9WgXcQ].m4a');
    });
  });

  // Goes online, so it only runs on request:
  // set IMPORT_TEST=1, then flutter test test/importer_test.dart
  test(
    'imports a real playlist',
    () async {
      final dir = Directory.systemTemp.createTempSync('import');
      addTearDown(() => dir.deleteSync(recursive: true));
      final job = PlaylistImport();
      const link = // Creative Commons music by Kevin MacLeod.
          'https://www.youtube.com/playlist?list=PLx53r85FKaLyb330JlHpPCOgr60pcCm-6';
      final ok = await job.run(link, dir.path, {});
      printOnFailure('${job.problem} ${job.failures}');
      expect(ok, isTrue);
      expect(job.added, greaterThan(0));
      final files = dir.listSync().whereType<File>().toList();
      for (final f in files) {
        final t = readTags(f);
        // ignore: avoid_print
        print(
          '${f.uri.pathSegments.last} | ${t.artist} | ${t.title} | '
          '${t.durationMs} ms',
        );
        expect(t.title, isNotEmpty);
      }
      final have = {for (final f in files) youtubeIdOf(f.path)!};
      await job.run(link, dir.path, have);
      expect((job.added, job.alreadyHere), (0, have.length));
    },
    skip: Platform.environment['IMPORT_TEST'] == null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
