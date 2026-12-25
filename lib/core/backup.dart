import 'dart:convert';
import 'dart:typed_data';

import 'later.dart';
import 'playlists.dart';
import 'song.dart';
import 'synced_file.dart';
import 'zip.dart';

/// Playlists, settings and loudness measurements in one ZIP. The playlists in
/// it are ordinary files, so it can also be unpacked into the music folder.
class Backup {
  /// In the order they are shown.
  final Map<String, List<PlaylistEntry>> playlists;
  final Map<String, dynamic> settings;

  /// The songs to download later.
  final List<String> later;

  /// What [Loudness] has measured, so another device needn't do it again.
  final Map<String, dynamic> loudness;

  Backup({
    required this.playlists,
    this.settings = const {},
    this.later = const [],
    this.loudness = const {},
  });

  Uint8List toZip() => writeZip({
    for (final MapEntry(key: name, value: entries) in playlists.entries)
      'Playlists/$name.m3u8': utf8.encode(formatM3u(entries)),
    if (playlists.isNotEmpty)
      'Playlists/order.txt': utf8.encode('${playlists.keys.join('\n')}\n'),
    if (later.isNotEmpty)
      '$configFolder/${LaterList.fileName}': utf8.encode(
        '${later.join('\n')}\n',
      ),
    'settings.json': utf8.encode(jsonEncode(settings)),
    'loudness.json': utf8.encode(jsonEncode(loudness)),
  });

  /// Throws a [FormatException] if [zip] isn't a backup. [root] is the music
  /// folder. Files are found by name alone, in case somebody repacked the ZIP
  /// with a folder around them.
  factory Backup.fromZip(Uint8List zip, String root) {
    final lists = <String, List<PlaylistEntry>>{};
    var order = const <String>[], later = const <String>[];
    List<String> lines(Uint8List data) =>
        utf8.decode(data, allowMalformed: true).split(RegExp(r'[\r\n]+'));
    Map<String, dynamic>? settings, loudness;
    readZip(zip).forEach((path, data) {
      final file = path.split('/').last;
      final ext = file.split('.').last.toLowerCase();
      if (ext == 'm3u8' || ext == 'm3u') {
        final name = baseTitle(file);
        if (playlistNameProblem(name) != null) return;
        lists.putIfAbsent(name, () => parseM3u(decodeM3u(data), root));
      } else if (file == 'order.txt') {
        order = lines(data);
      } else if (file == LaterList.fileName) {
        later = [
          for (final l in lines(data))
            if (l.trim().isNotEmpty) l.trim(),
        ];
      } else if (file == 'settings.json') {
        settings = _json(data);
      } else if (file == 'loudness.json') {
        loudness = _json(data);
      }
    });
    if (lists.isEmpty && settings == null) {
      throw const FormatException('Not a backup');
    }
    return Backup(
      playlists: {
        for (final name in {...order, ...lists.keys}) name: ?lists[name],
      },
      settings: settings ?? const {},
      later: later,
      loudness: loudness ?? const {},
    );
  }

  static Map<String, dynamic>? _json(Uint8List data) {
    final j = jsonDecode(utf8.decode(data));
    return j is Map<String, dynamic> ? j : null;
  }
}
