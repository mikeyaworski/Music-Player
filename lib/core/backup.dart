import 'dart:convert';
import 'dart:typed_data';

import 'later.dart';
import 'library.dart' show playlistFolder;
import 'playlists.dart';
import 'song.dart';
import 'synced_file.dart';
import 'zip.dart';

/// Playlists, settings and loudness measurements in one ZIP. The playlists in
/// it are ordinary files, so it can also be unpacked into the music folder.
class Backup {
  /// In the order they are shown.
  final Map<String, List<PlaylistEntry>> playlists;

  /// The folder within the one for playlists, for those that are in one.
  final Map<String, String> places;

  /// The playlists and folders, see [PlaylistStore.order].
  final List<String> order;
  final Map<String, dynamic> settings;

  /// The songs to download later.
  final List<String> later;

  /// What [Loudness] has measured, so another device needn't do it again.
  final Map<String, dynamic> loudness;

  Backup({
    required this.playlists,
    this.places = const {},
    this.order = const [],
    this.settings = const {},
    this.later = const [],
    this.loudness = const {},
  });

  Uint8List toZip() => writeZip({
    for (final MapEntry(key: name, value: entries) in playlists.entries)
      if (places[name] case final place? when place.isNotEmpty)
        '$playlistFolder/$place/$name.m3u8': utf8.encode(
          formatM3u(entries, place),
        )
      else
        '$playlistFolder/$name.m3u8': utf8.encode(formatM3u(entries)),
    if (playlists.isNotEmpty)
      '$playlistFolder/order.txt': utf8.encode(
        '${(order.isEmpty ? playlists.keys : order).join('\n')}\n',
      ),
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
    final lists = <String, List<PlaylistEntry>>{}, places = <String, String>{};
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
        if (lists.containsKey(name)) return;
        final place = _placeIn(path);
        lists[name] = parseM3u(decodeM3u(data), root, place);
        if (place.isNotEmpty) places[name] = place;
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
      places: places,
      order: {...order, ...lists.keys}.where((n) => n.isNotEmpty).toList(),
      settings: settings ?? const {},
      later: later,
      loudness: loudness ?? const {},
    );
  }

  /// The folder of a playlist in the ZIP, or empty if it isn't one that the app
  /// would make.
  static String _placeIn(String path) {
    final parts = path.split('/')..removeLast();
    final inside = parts.sublist(parts.indexOf(playlistFolder) + 1);
    if (inside.length == parts.length) return '';
    final folders = inside.skip(inside.firstOrNull == archiveFolder ? 1 : 0);
    return folders.length > 1 ||
            folders.any((f) => playlistNameProblem(f) != null)
        ? ''
        : inside.join('/');
  }

  static Map<String, dynamic>? _json(Uint8List data) {
    final j = jsonDecode(utf8.decode(data));
    return j is Map<String, dynamic> ? j : null;
  }
}
