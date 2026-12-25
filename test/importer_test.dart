import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/tags.dart';

void main() {
  test('understands YouTube links', () {
    const v = 'dQw4w9WgXcQ', p = 'PLabc_-9';
    for (final (link, video, playlist) in [
      ('https://www.youtube.com/playlist?list=$p', null, p),
      (' https://music.youtube.com/playlist?list=$p&si=x ', null, p),
      ('https://youtu.be/$v?list=$p', v, p),
      ('https://m.youtube.com/watch?v=$v&list=$p&index=2', v, p),
      ('https://www.youtube.com/watch?v=$v&t=10s', v, null),
      ('https://youtu.be/$v?si=x', v, null),
      ('https://www.youtube.com/shorts/$v', v, null),
      // An automatic mix, which nobody asked for.
      ('https://www.youtube.com/watch?v=$v&list=RD$v&start_radio=1', v, null),
    ]) {
      final got = YoutubeLink(link);
      expect((got.video, got.playlist), (video, playlist), reason: link);
    }
    for (final bad in [
      '', 'hello', 'https://www.youtube.com/', 'https://youtu.be/short', //
      'https://evilyoutube.com/watch?v=$v',
      'https://www.youtube.com/playlist?list=a%20--exec',
      'https://www.youtube.com/watch?v=--exec=calc',
      'https://open.spotify.com/playlist/37i9dQ',
    ]) {
      expect(
        () => YoutubeLink(bad),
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
        ('A - Song (lyric video)', 'A - Song'),
        ('A - Song (Official Lyric Video) [HD]', 'A - Song'),
        ('A - Song [Official 4K Music Video]', 'A - Song'),
        ('A - Song (Lyrics / Lyric Video)', 'A - Song'),
        ('A - Song (Official Video - 4K Remaster)', 'A - Song'),
        ('A - Song (Visualizer) (feat. B)', 'A - Song (feat. B)'),
        ('A - Song 【Official MV】', 'A - Song'),
        ('A - Song | Official Audio', 'A - Song'),
        ('A - Song - Official Lyric Video', 'A - Song'),
        ('A - Song - Lyrics', 'A - Song'),
        ('A - Song Official Music Video HD', 'A - Song'),
        ('A - Song (Vídeo Oficial)', 'A - Song'),
        ('A - Song M/V', 'A - Song'),
        // All of these are about the song.
        ('India.Arie - Video', 'India.Arie - Video'),
        ('A - Video Killed the Radio Star', 'A - Video Killed the Radio Star'),
        ('A - Song (Full Version)', 'A - Song (Full Version)'),
        ('A - Song (Official Remix)', 'A - Song (Official Remix)'),
        ('A - Song (Live) - Remastered', 'A - Song (Live) - Remastered'),
        ('A - Song (Original Mix)', 'A - Song (Original Mix)'),
        ('A - Music (With You)', 'A - Music (With You)'),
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
      final job = YoutubeImport();
      const link = // Creative Commons music by Kevin MacLeod.
          'https://www.youtube.com/playlist?list=PLx53r85FKaLyb330JlHpPCOgr60pcCm-6';
      final ok = await job.run(link, dir.path, {});
      printOnFailure('${job.problem} ${job.failures}');
      expect(ok, isTrue);
      expect(job.added, greaterThan(0));
      expect(job.log.join('\n'), contains('[download] Destination'));
      // ignore: avoid_print
      print(job.log.join('\n'));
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

      // One video out of that playlist.
      final one = have.first;
      final video =
          'https://www.youtube.com/watch?v=$one&list=${link.split('=').last}';
      for (final f in files) {
        f.deleteSync();
      }
      expect(await job.run(video, dir.path, {}), isTrue);
      expect(youtubeIdOf(dir.listSync().single.path), one);
      expect(await job.run(video, dir.path, {one}), isTrue);
      expect((job.added, job.alreadyHere), (0, 1));
    },
    skip: Platform.environment['IMPORT_TEST'] == null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
