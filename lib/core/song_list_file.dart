import 'dart:convert';
import 'dart:typed_data';

import 'importer.dart';
import 'song.dart';
import 'spotify.dart';
import 'zip.dart';

/// Reads the playlists in a CSV file from Exportify, TuneMyMusic or something
/// alike, or in a ZIP of those, which is what Exportify makes of all playlists.
/// Throws an [ImportProblem] if there are none.
List<SpotifyPlaylist> readSongLists(String fileName, Uint8List bytes) {
  if (!fileName.toLowerCase().endsWith('.zip')) {
    return _readCsv(fileName, bytes);
  }
  final lists = <SpotifyPlaylist>[];
  ImportProblem? problem;
  try {
    readZip(bytes, limit: 256 << 20).forEach((path, data) {
      if (!path.toLowerCase().endsWith('.csv')) return;
      try {
        lists.addAll(_readCsv(path, data));
      } on ImportProblem catch (e) {
        problem = e; // Such as an empty playlist, or the saved albums.
      }
    });
  } on FormatException {
    throw const ImportProblem('That ZIP can\'t be read.');
  }
  if (lists.isNotEmpty) return lists;
  throw problem ?? const ImportProblem('There is no CSV file in that ZIP.');
}

const _titles = {'track name', 'track title', 'title', 'track', 'song', 'name'};
const _artists = {
  'artist name(s)', 'artist name', 'artist names', 'artists', 'artist', //
};
const _lengths = {'track duration (ms)', 'duration (ms)', 'duration_ms'};
const _ids = {'track uri', 'spotify - id', 'spotify uri', 'spotify id'};

List<SpotifyPlaylist> _readCsv(String fileName, Uint8List bytes) {
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = latin1.decode(bytes); // Saved again by an older program.
  }
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final rows = parseCsv(text);
  final header = rows.isEmpty
      ? const <String>[]
      : [for (final h in rows.first) h.trim().toLowerCase()];
  int column(Set<String> names) => header.indexWhere(names.contains);
  var title = column(_titles), artist = column(_artists);
  var length = column(_lengths), id = column(_ids);
  final list = header.indexOf('playlist name'), type = header.indexOf('type');
  var exportify = artist >= 0 && header[artist].endsWith('(s)');
  // Exportify translates its column names, but not their order.
  if (title < 0 &&
      rows.length > 1 &&
      rows[1].length > 12 &&
      RegExp('^spotify:(?:track|local|episode):').hasMatch(rows[1].first)) {
    (id, title, artist, length) = (0, 1, 3, 12);
    exportify = true;
  }
  if (title < 0 || artist < 0) {
    throw const ImportProblem(
      'That file has no columns with song titles and artists. Exports from '
      'Exportify and TuneMyMusic work.',
    );
  }

  final base = baseTitle(fileName.replaceAll('\\', '/'));
  // Exportify puts these in place of spaces and most signs.
  final own = exportify ? base.replaceAll('_', ' ').trim() : base;
  final tracks = <String, List<SpotifyTrack>>{};
  final nameless = <String, int>{};
  for (final row in rows.skip(1)) {
    String cell(int i) => i < 0 || i >= row.length ? '' : row[i].trim();
    // TuneMyMusic also lists artists that the user follows.
    if (cell(type).toLowerCase() == 'artist') continue;
    final uri = cell(id);
    if (uri.startsWith('spotify:episode:')) continue;
    final name = cell(list).isEmpty ? own : cell(list);
    if (cell(title).isEmpty) {
      if (row.any((c) => c.trim().isNotEmpty)) {
        nameless[name] = (nameless[name] ?? 0) + 1;
      }
      continue;
    }
    final by = _names(cell(artist), several: exportify);
    (tracks[name] ??= []).add(
      SpotifyTrack(
        switch (uri) {
          '' => '$by ${cell(title)}',
          _ when uri.contains(':') => uri,
          _ => 'spotify:track:$uri',
        },
        cell(title),
        by,
        durationMs: int.tryParse(cell(length)) ?? 0,
      ),
    );
  }
  if (tracks.isEmpty) {
    throw ImportProblem('No songs were found in $base.');
  }
  return [
    for (final MapEntry(key: name, value: songs) in tracks.entries)
      SpotifyPlaylist(
        name,
        songs,
        notice: switch (nameless[name]) {
          null => null,
          final n =>
            '$n ${n == 1 ? 'song' : 'songs'} in "$name" had no title in the '
                'file, so ${n == 1 ? 'it was' : 'they were'} left out.',
        },
      ),
  ];
}

/// Exportify has "A, B", with a backslash before commas that belong to a name;
/// other versions of it have "A;B". Elsewhere a comma could be either, so the
/// names are left together.
List<String> _names(String cell, {required bool several}) {
  final parts = !several
      ? [cell]
      : cell.contains(';')
      ? cell.split(';')
      : cell.split(RegExp(r'(?<!\\),\s*'));
  return [
    for (final p in parts)
      if (p.trim().isNotEmpty) p.replaceAll(r'\,', ',').trim(),
  ];
}

/// Splits CSV text into rows. Quoted cells may have line breaks in them.
List<List<String>> parseCsv(String text) {
  // Spreadsheets in many countries save it with semicolons.
  final firstLine = text.split('\n').first;
  int count(String s) => s.allMatches(firstLine).length;
  final comma = [',', ';', '\t'].reduce((a, b) => count(b) > count(a) ? b : a);

  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endRow() {
    row.add('$cell');
    cell.clear();
    if (row.length > 1 || row.first.trim().isNotEmpty) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == comma) {
      row.add('$cell');
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      endRow();
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}
