import 'dart:convert';
import 'dart:io';

import 'importer.dart';

/// A video or song that a search found.
class YoutubeResult {
  final String id, title;

  /// The artist, or the channel for a video. Empty if unknown.
  final String by;
  final String album;

  /// 0 if unknown.
  final int durationMs;
  const YoutubeResult(
    this.id,
    this.title, {
    this.by = '',
    this.album = '',
    this.durationMs = 0,
  });
}

/// Looks songs up with yt-dlp, one search at a time.
///
/// It only reads the page of results, as somebody who searches in the browser
/// would, and doesn't look into the videos on it. That page has about 20, so
/// showing fewer than [count] wouldn't ask any less of YouTube.
class YoutubeSearch {
  static const count = 10;

  /// Tests put a stand-in for yt-dlp here.
  final Future<Process> Function(
    String tool,
    List<String> args, {
    String? workingDirectory,
  })
  startProcess;
  final void Function(int pid) killProcess;
  final Directory Function(String name) createTemp;
  YoutubeSearch({
    required this.startProcess,
    required this.killProcess,
    this.createTemp = _createTemp,
  });
  static Directory _createTemp(String name) =>
      Directory.systemTemp.createTempSync(name);

  /// What yt-dlp says, newest last.
  final List<String> log = [];

  /// Called when there is more in [log].
  void Function() onLog = () {};

  void _say(String line) {
    line = line.trimRight();
    if (line.isEmpty || _cancelled) return;
    log.add(line);
    onLog();
  }

  Process? _process;
  bool _cancelled = false;

  /// Ends the search; what [run] gives then doesn't matter.
  void cancel() {
    _cancelled = true;
    final pid = _process?.pid;
    if (pid != null) killProcess(pid);
  }

  static List<String> arguments(String text, {required bool music}) => [
    '--ignore-config', '--flat-playlist', '--dump-single-json', //
    '--no-quiet', '--encoding', 'utf-8', '--playlist-end', '$count',
    // yt-dlp leaves the artist and length out of what it says about songs, but
    // YouTube's answer has them. This keeps that in a file.
    if (music) ...['--write-pages', '--trim-filenames', '60'],
    '--',
    music
        ? '${Uri.https('music.youtube.com', '/search', {'q': text})}#songs'
        : 'ytsearch$count:$text',
  ];

  /// Throws an [ImportProblem] if it doesn't work out.
  Future<List<YoutubeResult>> run(String text, {required bool music}) async {
    _cancelled = false;
    log.clear();
    Directory? temp;
    try {
      temp = createTemp('music-player-search');
      final p = _process = await startProcess(
        'yt-dlp',
        arguments(text, music: music),
        workingDirectory: temp.path,
      );
      if (_cancelled) killProcess(p.pid);
      const decoder = Utf8Decoder(allowMalformed: true);
      var json = '';
      final errors = StringBuffer();
      Stream<String> lines(Stream<List<int>> from) =>
          from.transform(decoder).transform(const LineSplitter());
      await Future.wait([
        // The answer is a single line in between the messages.
        lines(p.stdout).forEach((l) => l.startsWith('{') ? json = l : _say(l)),
        lines(p.stderr).forEach((l) {
          errors.writeln(l);
          _say(l);
        }),
      ]);
      final code = await p.exitCode;
      _process = null; // Windows may give its number to another program.
      if (_cancelled) return const [];
      if (code != 0) {
        throw ImportProblem(
          ytDlpProblem('$errors', otherwise: 'The search failed.'),
        );
      }
      final results = parse(jsonDecode(json) as Map<String, dynamic>);
      if (!music) return results;
      final details = <String, YoutubeResult>{};
      for (final f in temp.listSync().whereType<File>()) {
        if (!f.path.endsWith('.dump')) continue;
        try {
          details.addAll(songDetails(jsonDecode(f.readAsStringSync())));
        } on FormatException {
          // The web page, rather than an answer.
        } on FileSystemException {
          // Not text. The results are still good without it.
        }
      }
      return [for (final r in results) details[r.id] ?? r];
    } on ProcessException {
      throw ImportProblem(missingYtDlp);
    } on FormatException {
      throw const ImportProblem(
        'yt-dlp gave an answer that couldn\'t be read.',
      );
    } on FileSystemException catch (e) {
      throw ImportProblem(
        'The search failed: ${e.osError?.message ?? e.message}',
      );
    } finally {
      _process = null;
      try {
        temp?.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows cleans its temporary folder up itself.
      }
    }
  }

  /// Reads yt-dlp's list. Channels, playlists and live streams are left out.
  static List<YoutubeResult> parse(Map<String, dynamic> list) => [
    for (final e in list['entries'] as List? ?? const [])
      if (e is Map &&
          isVideoId('${e['id']}') &&
          e['live_status'] != 'is_live' &&
          e['live_status'] != 'is_upcoming')
        YoutubeResult(
          '${e['id']}',
          '${e['title'] ?? e['id']}',
          by: '${e['channel'] ?? e['uploader'] ?? ''}',
          durationMs: ((e['duration'] as num? ?? 0) * 1000).round(),
        ),
  ];

  /// Finds the songs in YouTube Music's own answer, by ID. Each has a column
  /// with its title, and one such as "Artist • Album • 3:45".
  static Map<String, YoutubeResult> songDetails(Object? answer) {
    final found = <String, YoutubeResult>{};
    String column(Object? row, int i) {
      if (row case {'flexColumns': final List columns}
          when i < columns.length) {
        if (columns[i] case {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {'runs': final List runs},
          },
        }) {
          return [
            for (final r in runs)
              if (r case {'text': final String text}) text,
          ].join();
        }
      }
      return '';
    }

    void look(Object? node) {
      if (node is List) return node.forEach(look);
      if (node is! Map) return;
      final row = node['musicResponsiveListItemRenderer'];
      if (row case {'playlistItemData': {'videoId': final String id}}) {
        final parts = column(
          row,
          1,
        ).split('•').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
        final length = parts.isEmpty ? 0 : _milliseconds(parts.last);
        if (length > 0) parts.removeLast();
        final title = column(row, 0);
        if (title.isNotEmpty) {
          found[id] = YoutubeResult(
            id,
            title,
            by: parts.firstOrNull ?? '',
            album: parts.length > 1 ? parts[1] : '',
            durationMs: length,
          );
        }
      }
      node.values.forEach(look);
    }

    look(answer);
    return found;
  }

  /// Reads "3:45" or "1:02:03"; 0 for anything else.
  static int _milliseconds(String s) =>
      !RegExp(r'^\d+(:\d\d){1,2}$').hasMatch(s)
      ? 0
      : s.split(':').fold(0, (sum, n) => sum * 60 + int.parse(n)) * 1000;
}
