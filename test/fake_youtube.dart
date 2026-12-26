import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Stands in for a program that has already finished. Nothing is started.
class FakeProcess extends Fake implements Process {
  final String out, err;
  FakeProcess(this.out, this.err);
  @override
  int get pid => 0;
  @override
  Stream<List<int>> get stdout => Stream.value(utf8.encode(out));
  @override
  Stream<List<int>> get stderr => Stream.value(utf8.encode(err));
  @override
  Future<int> get exitCode async => err.isEmpty ? 0 : 1;
}

/// Plays yt-dlp and ffmpeg: searches that find a few songs, all of which can
/// be downloaded except result00003.
Future<Process> fakeYoutube(
  String tool,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
  bool runInShell = false,
  ProcessStartMode mode = ProcessStartMode.normal,
}) async {
  if (args.last.endsWith('version')) return FakeProcess('fake', '');
  if (tool == 'ffmpeg') {
    File(args[args.indexOf('-i') + 1]).copySync(args.last);
    return FakeProcess('', '');
  }
  if (args.contains('--dump-single-json')) {
    if (!args.contains('--write-pages')) {
      return FakeProcess(
        '[youtube:search] Downloading page 1\n${jsonEncode({'entries': _videos})}\n',
        '',
      );
    }
    File('$workingDirectory/page.dump').writeAsStringSync('<html>');
    File('$workingDirectory/search.dump').writeAsStringSync(jsonEncode(_songs));
    return FakeProcess(
      jsonEncode({
        'entries': [
          {'id': 'result00004', 'title': 'Café del Mar'},
          {'id': 'result00005', 'title': 'Café del Mar (Live)'},
          {'id': 'result00006', 'title': 'Unknown length'},
        ],
      }),
      '',
    );
  }
  final id = args.last.split('=').last;
  if (id == 'result00003') return FakeProcess('', 'ERROR: Not available');
  File('test/fixtures/a.m4a').copySync('$workingDirectory/$id.m4a');
  File('$workingDirectory/$id.info.json')
      .writeAsStringSync(jsonEncode({'id': id, 'title': 'New $id'}));
  return FakeProcess('', '');
}

const _videos = [
  {
    'id': 'result00001', 'title': 'Café del Mar (Official Video)', //
    'channel': 'Björk', 'duration': 251.0,
  },
  {'id': 'UC1234567890123456789012', 'title': 'Björk'},
  {
    'id': 'result00007', 'title': 'Radio, all day', //
    'channel': 'Radio', 'live_status': 'is_live',
  },
  {
    'id': 'result00002', 'title': 'Björk - Café del Mar (Live at the beach)', //
    'channel': 'Concerts', 'duration': 3723,
  },
  {
    'id': 'result00003', 'title': 'Café del Mar but it is a cover', //
    'channel': 'Somebody', 'duration': 198,
  },
];

Map<String, Object> _row(String id, String title, List<String> about) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [
      for (final texts in [
        [title],
        about,
      ])
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                for (final t in texts) {'text': t},
              ],
            },
          },
        },
    ],
  },
};

final _songs = {
  'contents': {
    'tabbedSearchResultsRenderer': {
      'tabs': [
        {
          'musicShelfRenderer': {
            'contents': [
              _row('result00004', 'Café del Mar', [
                'Björk',
                ' & ',
                'Friends',
                ' • ',
                'Late Nights',
                ' • ',
                '4:05', //
              ]),
              _row('result00005', 'Café del Mar (Live)', [
                'Björk', ' • ', 'On Stage', ' • ', '1:02:03', //
              ]),
            ],
          },
        },
      ],
    },
  },
};
