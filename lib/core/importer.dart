import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'files.dart';

/// What a YouTube link points to: a video, a playlist, or a video that was
/// opened from a playlist.
class YoutubeLink {
  final String? video, playlist;
  const YoutubeLink._(this.video, this.playlist);

  /// Throws an [ImportProblem] that explains what's wrong with the link.
  factory YoutubeLink(String input) {
    final uri = Uri.tryParse(input.trim());
    final host = uri?.host.toLowerCase() ?? '';
    if (host.endsWith('spotify.com') || input.trim().startsWith('spotify:')) {
      throw const ImportProblem(
        'Spotify songs can\'t be downloaded. Paste a YouTube link instead.',
      );
    }
    final path = uri?.pathSegments ?? const <String>[];
    String? video, playlist;
    if (host == 'youtu.be') {
      video = path.firstOrNull;
    } else if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
      video = path.length > 1 && {'shorts', 'live', 'embed'}.contains(path[0])
          ? path[1]
          : uri!.queryParameters['v'];
    } else {
      throw const ImportProblem('That isn\'t a YouTube link.');
    }
    if (!_videoId.hasMatch(video ?? '')) video = null;
    playlist = uri!.queryParameters['list'];
    if (!RegExp(r'^[A-Za-z0-9_-]{2,}$').hasMatch(playlist ?? '') ||
        // YouTube adds its endless automatic mixes to links by itself.
        video != null && playlist!.startsWith('RD')) {
      playlist = null;
    }
    if (video == null && playlist == null) {
      throw const ImportProblem(
        'That link doesn\'t lead to a YouTube video or playlist.',
      );
    }
    return YoutubeLink._(video, playlist);
  }

  /// Reads links that are separated by spaces, commas or new lines.
  static List<YoutubeLink> all(String input) {
    final parts = input.split(RegExp(r'[\s,]+')).where((s) => s.isNotEmpty);
    if (parts.length < 2) return [YoutubeLink(input)];
    return parts.map((part) {
      try {
        return YoutubeLink(part);
      } on ImportProblem catch (e) {
        throw ImportProblem('$part: ${e.message}');
      }
    }).toList();
  }
}

final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');
bool isVideoId(String s) => _videoId.hasMatch(s);

/// The YouTube ID at the end of a file name, as in "Artist - Title [ID].m4a".
String? youtubeIdOf(String path) =>
    RegExp(r'\[([A-Za-z0-9_-]{11})\]\.\w+$').firstMatch(path)?.group(1);

class ImportProblem implements Exception {
  final String message;
  const ImportProblem(this.message);
}

String _missing(String tool) =>
    '$tool wasn\'t found. Install it and make sure it\'s on your PATH, '
    'then restart Music Player.';
final missingYtDlp = _missing('yt-dlp');

/// The last error in what yt-dlp or ffmpeg said.
String ytDlpProblem(String errors, {required String otherwise}) {
  final lines = errors.split('\n').where((l) => l.contains('ERROR:'));
  final line = lines.isEmpty ? '' : lines.last.split('ERROR:').last.trim();
  return line.isEmpty ? otherwise : line;
}

/// Tags and file name for a video, worked out from what yt-dlp knows about it.
class VideoTags {
  final String id, title, artist, album, albumArtist, year, track, genre;
  VideoTags._(
    this.id,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.year,
    this.track,
    this.genre,
  );

  factory VideoTags(Map<String, dynamic> info) {
    String text(String key) {
      final v = info[key];
      final s = v is List ? v.join(', ') : '${v ?? ''}';
      return s.replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    var title = cleanTitle(text('track'));
    var artist = text('artists').isNotEmpty ? text('artists') : text('artist');
    if (title.isEmpty) {
      title = cleanTitle(text('title'));
      // Most uploads that lack song details are named "Artist - Title".
      final split = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(title);
      if (split != null) {
        if (artist.isEmpty) artist = split.group(1)!;
        title = split.group(2)!;
      }
    }
    if (artist.isEmpty) {
      // "Artist - Topic" channels are YouTube's own, one per artist.
      final channel = text('channel').isEmpty
          ? text('uploader')
          : text('channel');
      final topic = RegExp(r'^(.+) - Topic$').firstMatch(channel);
      if (topic != null) artist = topic.group(1)!;
    }
    return VideoTags._(
      text('id'),
      title,
      artist,
      text('album'),
      text('album_artists').isNotEmpty
          ? text('album_artists')
          : text('album_artist'),
      text('release_year'),
      text('track_number'),
      text('genres').isNotEmpty ? text('genres') : text('genre'),
    );
  }

  // Words that are about the video rather than the song. The second group
  // only counts next to one of the first: "(Full HD Version)" goes, but
  // "(Full Version)" stays.
  static const _videoWord =
      r'(?:officiall?|oficial|officiel|v[ií]deo\s?clip|v[ií]deos?|clip|audio|'
      r'lyrics?|letras?|paroles|visuali[sz]er|visuals?|m/?v|hd|hq|uhd|[48]k|'
      r'\d{3,4}p|60\s?fps)';
  static const _fillerWord =
      r'(?:the|a|with|w/|and|&|\+|in|on|by|full|music|original|high|quality|'
      r'only|color|colour|coded|screen|version|remaster(?:ed)?|upgrade|new)';
  static final _note = RegExp(
    '^(?=.*(?<![\\w])$_videoWord(?![\\w]))'
    '(?:(?:$_videoWord|$_fillerWord)(?:[\\s,.:/-]+|\$))+\$',
    caseSensitive: false,
  );
  static final _endPhrase = RegExp(
    r'\s+(?:(?:the\s+)?officiall?\s+(?:(?:music|lyrics?|hd|hq|4k)\s+)*'
    r'(?:video(?:\s?clip)?|audio|visuali[sz]er|clip|m/?v)|'
    r'(?:music|lyrics?)\s+video|with\s+lyrics|hd|hq|4k|m/v)$',
    caseSensitive: false,
  );

  /// Keeps only what is about the song: drops notes such as "(Lyric Video)" or
  /// "| Official Audio", but not "(Live)" or "(Remix)", which say which version
  /// it is.
  static String cleanTitle(String s) {
    bool isNote(String part) => _note.hasMatch(part.trim());
    var t = s.replaceAllMapped(
      RegExp(r'\s*[(\[{【（]([^()\[\]{}【】（）]*)[)\]}】）]'),
      (m) => m[1]!.trim().isEmpty || isNote(m[1]!) ? '' : m[0]!,
    );
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (var before = ''; before != t;) {
      before = t;
      final end = RegExp(r'^(.*\S)\s*(\||//|•|\s[-–—])\s*(\S[^|•]*)$')
          .firstMatch(t);
      if (end != null && isNote(end[3]!)) {
        // "Artist - Video" may well be a song of that name.
        final maybeSong =
            RegExp(r'[-–—]').hasMatch(end[2]!) &&
            !end[3]!.trim().contains(' ') &&
            !RegExp(r'\s[-–—]\s').hasMatch(end[1]!);
        if (!maybeSong) t = end[1]!.trim();
      }
      final cut = t.replaceFirst(_endPhrase, '').trim();
      if (!RegExp(r'(?:^|[-–—|])$').hasMatch(cut)) t = cut;
    }
    return t.isEmpty ? s : t;
  }

  /// Without characters that Windows or Android don't allow in names.
  String get fileName {
    var name = artist.isEmpty ? title : '$artist - $title';
    const swaps = {'"': "'", ':': ' -', '/': ', ', '\\': ', ', '|': '-'};
    swaps.forEach((from, to) => name = name.replaceAll(from, to));
    name = name
        .replaceAll(RegExp(r'[<>?*\x00-\x1f]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(' ,', ',')
        .replaceAll(RegExp(r'^[.\s]+'), '');
    if (name.length > 140) name = name.substring(0, 140);
    name = name.trim();
    return '${name.isEmpty ? 'Untitled' : name} [$id].m4a';
  }

  List<String> get ffmpegArgs => [
    for (final MapEntry(:key, :value) in {
      'title': title,
      'artist': artist,
      'album': album,
      'album_artist': albumArtist,
      'date': year,
      'track': track,
      'genre': genre,
      'comment': 'https://www.youtube.com/watch?v=$id',
    }.entries)
      if (value.isNotEmpty) ...['-metadata', '$key=$value'],
  ];
}

/// Downloads a YouTube video or playlist, except what the library already has,
/// with the yt-dlp and ffmpeg installed on this computer.
class YoutubeImport extends ChangeNotifier {
  bool running = false, _cancelled = false;
  String status = '';
  String? problem;
  int done = 0, total = 0;
  double fraction = 0;
  final List<({String title, String reason})> failures = [];

  /// What to search for to find the failed songs elsewhere. Private and
  /// deleted videos aren't in it, as YouTube doesn't tell their names.
  List<String> get failedSongs => [
    for (final f in failures)
      if (!RegExp(r'^\[.*\]$').hasMatch(f.title) && !_videoId.hasMatch(f.title))
        VideoTags.cleanTitle(f.title),
  ];

  /// What yt-dlp and ffmpeg say, newest last.
  final List<String> log = [];
  bool _progressLine = false;
  int added = 0, alreadyHere = 0;

  /// Every video of the last import, in order, also those already here.
  List<String> ids = const [];

  /// How many entries of the playlist are a video it already had.
  int repeats = 0;
  Process? _process;

  /// Tests put stand-ins for yt-dlp and ffmpeg here.
  var startProcess = Process.start;
  void Function(int pid) killProcess = (pid) =>
      // yt-dlp starts helper processes; /T ends those as well.
      Process.run('taskkill', ['/PID', '$pid', '/T', '/F']);

  /// Consecutive [progress] lines take each other's place.
  void _log(String line, {bool progress = false}) {
    line = line.trimRight();
    if (line.isEmpty) return;
    if (progress && _progressLine && log.isNotEmpty) log.removeLast();
    _progressLine = progress;
    log.add(line);
    if (log.length > 2000) log.removeRange(0, 500);
    notifyListeners();
  }

  double get progress => total == 0 ? 0 : (done + fraction) / total;

  /// Imports everything that [links] lead to, one after the other. Returns true
  /// if it ran to the end. [have] holds the IDs already there. A link to a video
  /// in a playlist gets just that video, unless [wholePlaylist] is set.
  /// [onPlaylist] gets each playlist's videos in order, once they are done.
  Future<bool> run(
    String links,
    String folder,
    Set<String> have, {
    bool wholePlaylist = false,
    Future<void> Function(String name, List<String> ids)? onPlaylist,
  }) async {
    if (running) return false;
    running = true;
    _cancelled = false;
    problem = null;
    failures.clear();
    log.clear();
    done = total = added = alreadyHere = repeats = 0;
    ids = const [];
    fraction = 0;
    status = 'Getting ready…';
    notifyListeners();
    Directory? temp;
    try {
      final targets = YoutubeLink.all(links);
      temp = Directory.systemTemp.createTempSync('music-player-import');
      await _need('yt-dlp', ['--version'], temp);
      await _need('ffmpeg', ['-version'], temp);

      // First look up what there is to do, so that the progress covers it all.
      final lists = <({String? name, List<String> ids})>[];
      final titles = <String, String>{};
      final problems = <String>[];
      var entryCount = 0;
      for (final target in targets) {
        final playlist = target.playlist;
        if (playlist == null || target.video != null && !wholePlaylist) {
          lists.add((name: null, ids: [target.video!]));
          entryCount++;
          continue;
        }
        try {
          final (:name, :entries) = await _list(playlist, temp);
          if (_cancelled) return false;
          entryCount += entries.length;
          titles.addAll({for (final e in entries) e.id: e.title});
          lists.add((
            name: name,
            ids: {for (final e in entries) e.id}.toList(),
          ));
        } on ImportProblem catch (e) {
          if (targets.length == 1) rethrow;
          problems.add('Playlist $playlist: ${e.message}'); // Do the others.
        }
      }
      if (_cancelled) return false;
      if (problems.isNotEmpty) problem = problems.join('\n');
      final all = {for (final l in lists) ...l.ids};
      ids = all.toList();
      final missing = {...all.where((id) => !have.contains(id))};
      repeats = entryCount - all.length;
      alreadyHere = all.length - missing.length;
      total = missing.length;

      for (final (:name, :ids) in lists) {
        for (final id in ids) {
          if (!missing.remove(id)) continue; // Here, or tried already.
          if (_cancelled) return false;
          status = titles[id] ?? 'Downloading the song…';
          fraction = 0;
          notifyListeners();
          try {
            await _download(id, folder, temp);
            if (!_cancelled) added++;
          } on ImportProblem catch (e) {
            if (targets.length == 1 && titles.isEmpty) rethrow;
            if (!_cancelled) {
              failures.add((title: titles[id] ?? id, reason: e.message));
            }
          }
          done++;
        }
        if (_cancelled) return false;
        if (name != null) await onPlaylist?.call(name, ids);
      }
      return !_cancelled;
    } on ImportProblem catch (e) {
      if (!_cancelled) problem = e.message;
      return false;
    } on FormatException {
      problem = 'yt-dlp gave an answer that couldn\'t be read.';
      return false;
    } on FileSystemException catch (e) {
      problem = 'Couldn\'t save a file: ${e.osError?.message ?? e.message}';
      return false;
    } finally {
      try {
        temp?.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows cleans its temporary folder up itself.
      }
      running = false;
      _process = null;
      notifyListeners();
    }
  }

  /// Reads which videos a playlist has, and its name.
  Future<({String name, List<({String id, String title})> entries})> _list(
    String playlist,
    Directory temp,
  ) async {
    var json = '';
    final listing = await _run(
      'yt-dlp',
      [
        '--ignore-config', '--flat-playlist', '--dump-single-json', //
        '--no-quiet', '--encoding', 'utf-8', '--',
        'https://www.youtube.com/playlist?list=$playlist',
      ],
      temp,
      // The answer is a single line in between the messages.
      onLine: (line) => line.startsWith('{') ? json = line : _log(line),
    );
    if (_cancelled) {
      return (name: '', entries: const <({String id, String title})>[]);
    }
    if (listing.code != 0) throw ImportProblem(_reason(listing.errors));
    final list = jsonDecode(json) as Map<String, dynamic>;
    final entries = [
      for (final e in list['entries'] as List)
        if (_videoId.hasMatch('${e['id']}'))
          (id: '${e['id']}', title: '${e['title'] ?? e['id']}'),
    ];
    if (entries.isEmpty) {
      throw const ImportProblem(
        'No videos were found in that playlist. It may be empty or private.',
      );
    }
    return (name: '${list['title'] ?? ''}'.trim(), entries: entries);
  }

  Future<void> _download(String id, String folder, Directory temp) async {
    final got = await _run(
      'yt-dlp',
      [
        '--ignore-config', '--no-playlist', //
        // AAC plays on every device, and YouTube has it ready-made, so there
        // is normally no conversion and no loss of quality.
        '-f', 'bestaudio[ext=m4a]/bestaudio', '-x', '--audio-format', 'm4a',
        '--write-info-json', '--no-mtime', '--encoding', 'utf-8',
        '--newline', '--progress', '--progress-template',
        'download:%(progress._percent_str)s of '
            '%(progress._total_bytes_str)s at %(progress._speed_str)s',
        '-o', '%(id)s.%(ext)s', '--',
        'https://www.youtube.com/watch?v=$id',
      ],
      temp,
      onLine: (line) {
        final p = RegExp(r'^\s*([\d.]+)%').firstMatch(line);
        if (p != null) fraction = double.parse(p.group(1)!) / 100;
        _log(line, progress: p != null);
      },
    );
    final audio = File('${temp.path}/$id.m4a');
    final info = File('${temp.path}/$id.info.json');
    if (_cancelled) return;
    if (got.code != 0 || !audio.existsSync() || !info.existsSync()) {
      throw ImportProblem(_reason(got.errors));
    }
    final tags = VideoTags(
      jsonDecode(info.readAsStringSync()) as Map<String, dynamic>,
    );
    final tagged = File('${temp.path}/tagged-$id.m4a');
    final r = await _run('ffmpeg', [
      '-nostdin', '-v', 'error', '-y', '-i', audio.path, //
      '-map', '0:a:0', '-c', 'copy', '-map_metadata', '-1',
      '-map_chapters', '-1', ...tags.ffmpegArgs,
      '-movflags', '+faststart', tagged.path,
    ], temp);
    if (_cancelled) return;
    if (r.code != 0) throw ImportProblem(_reason(r.errors));
    // Copy, then rename, so Syncthing never picks up half a song.
    final part = File(joinPath(folder, '.syncthing.player-$id.tmp'));
    tagged.copySync(part.path);
    part.renameSync(joinPath(folder, tags.fileName));
    _log('Saved as ${tags.fileName}');
    for (final f in [audio, info, tagged]) {
      f.deleteSync();
    }
  }

  Future<void> _need(String tool, List<String> args, Directory dir) async {
    try {
      final r = await _run(tool, args, dir);
      if (r.code == 0) _log('$tool: ${r.output.split('\n').first}');
      if (r.code == 0 || _cancelled) return;
    } on ProcessException {
      // Reported below.
    }
    throw ImportProblem(_missing(tool));
  }

  Future<({int code, String output, String errors})> _run(
    String tool,
    List<String> args,
    Directory dir, {
    void Function(String line)? onLine,
  }) async {
    final p = _process = await startProcess(
      tool,
      args,
      workingDirectory: dir.path,
    );
    if (_cancelled) _kill();
    const decoder = Utf8Decoder(allowMalformed: true);
    final output = StringBuffer(), errors = StringBuffer();
    await Future.wait([
      if (onLine == null)
        p.stdout.transform(decoder).forEach(output.write)
      else
        p.stdout
            .transform(decoder)
            .transform(const LineSplitter())
            .forEach(onLine),
      p.stderr.transform(decoder).transform(const LineSplitter()).forEach((l) {
        errors.writeln(l);
        _log(l);
      }),
    ]);
    final code = await p.exitCode;
    _process = null; // Windows may give its number to another program.
    return (code: code, output: '$output', errors: '$errors');
  }

  static String _reason(String errors) =>
      ytDlpProblem(errors, otherwise: 'The download failed.');

  void cancel() {
    if (_cancelled || !running) return;
    _cancelled = true;
    status = 'Stopping…';
    _kill();
    notifyListeners();
  }

  void _kill() {
    final pid = _process?.pid;
    if (pid != null) killProcess(pid);
  }
}
