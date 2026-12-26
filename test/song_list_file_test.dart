import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/importer.dart';
import 'package:music_player/core/song_list_file.dart';
import 'package:music_player/core/spotify.dart';
import 'package:music_player/core/zip.dart';

Uint8List _bytes(String s) => utf8.encode(s);

// The columns of exportify.app, as of December 2026.
const _exportify =
    '"Track URI","Track Name","Artist URI(s)","Artist Name(s)","Album URI",'
    '"Album Name","Album Artist URI(s)","Album Artist Name(s)",'
    '"Album Release Date","Album Image URL","Disc Number","Track Number",'
    '"Track Duration (ms)","Track Preview URL","Explicit","Popularity","ISRC",'
    '"Added By","Added At"';
String _row(String uri, String title, String artists) =>
    '"$uri","$title","x","$artists","x","Album","x","Album Artist","2020",'
    '"","1","2","225834","","false","50","US","",""';

void main() {
  void check(List<SpotifyPlaylist> lists, String name) {
    final list = lists.single;
    expect((list.name, list.notice), (name, null));
    final [a, b, c] = list.tracks;
    expect((a.uri, a.title), ('spotify:track:1', 'He said "hi", twice'));
    expect(a.artists, ['Tyler, The Creator', 'Björk']);
    expect(a.durationMs, 225834);
    expect(b.uri, 'spotify:local:A:B:C:200');
    expect(c.title, 'Two\nlines');
    expect(c.artists, ['Muse']);
  }

  final rows = [
    _row(
      'spotify:track:1',
      'He said ""hi"", twice',
      r'Tyler\, The Creator, Björk',
    ),
    _row('spotify:local:A:B:C:200', 'C', 'A'),
    _row('spotify:episode:9', 'A podcast', 'Somebody'),
    _row('spotify:track:2', 'Two\nlines', 'Muse'),
  ].join('\n');

  test('reads Exportify', () {
    check(
      readSongLists('road_trip.csv', _bytes('$_exportify\n$rows\n')),
      'road trip',
    );
    // In German, and with Windows line ends.
    final german = _exportify
        .replaceAll('Track Name', 'Track-Name')
        .replaceAll('Track URI', 'Track-URI')
        .replaceAll('Artist Name(s)', 'Künstlername(n)')
        .replaceAll('Track Duration', 'Track-Dauer');
    check(
      readSongLists('road_trip.csv', _bytes('$german\r\n$rows')),
      'road trip',
    );
    // Another version of it.
    final other = readSongLists(
      'x.csv',
      _bytes(
        'Track URI,Track Name,Album Name,Artist Name(s),Duration (ms)\n'
        'spotify:track:1,One,Al,"A;B, C",1000',
      ),
    );
    expect(other.single.tracks.single.artists, ['A', 'B, C']);
    expect(other.single.tracks.single.durationMs, 1000);
  });

  test('reads TuneMyMusic', () {
    final lists = readSongLists(
      r'C:\My_Music.csv',
      _bytes(
        '\ufeffTrack name,Artist name,Album,Playlist name,Type,ISRC,Spotify - id\n'
        '"Believer","Imagine Dragons","Evolve","SSS","Playlist","U","0pq"\n'
        '"Hello","Adele","25","Favorite Songs","Favorite","",""\n'
        '"","Adele","","","Artist","","4dp"\n'
        '"","Unknown","","SSS","Playlist","","5"\n'
        '"Tune","Tyler, The Creator","","SSS","Playlist","","6"\n',
      ),
    );
    expect(lists.map((l) => l.name), ['SSS', 'Favorite Songs']);
    expect(lists.first.tracks.map((t) => t.uri), [
      'spotify:track:0pq', 'spotify:track:6', //
    ]);
    expect(lists.first.tracks.last.artists, ['Tyler, The Creator']);
    expect(lists.first.notice, contains('1 song in "SSS" had no title'));
    expect(lists.last.notice, null);
  });

  test('knows artists that are named together', () {
    const track = SpotifyTrack('u', 'Song', ['A One, B Two']);
    expect(TrackMatcher.isSame(track, 'A One', 'Song'), isTrue);
    expect(TrackMatcher.isSame(track, 'B Two & A One', 'Song'), isTrue);
    expect(TrackMatcher.isSame(track, 'C', 'Song'), isFalse);
  });

  test('reads other files', () {
    for (final text in [
      'Title;Artist\nCafé;Björk',
      'artist\ttitle\nBjörk\tCafé',
    ]) {
      for (final bytes in [_bytes(text), latin1.encode(text)]) {
        final list = readSongLists('My_list.csv', bytes).single;
        expect(list.name, 'My_list');
        expect(list.tracks.single.name, 'Björk - Café');
      }
    }
    String problem(String name, Uint8List bytes) {
      try {
        readSongLists(name, bytes);
      } on ImportProblem catch (e) {
        return e.message;
      }
      return '';
    }

    expect(problem('a.csv', _bytes('')), contains('no columns'));
    expect(problem('a.csv', _bytes('a,b\n1,2')), contains('no columns'));
    expect(problem('a.csv', _bytes('title,artist\n')), contains('No songs'));
    expect(problem('a.zip', _bytes('x')), contains('ZIP'));
    expect(
      problem(
        'a.zip',
        writeZip({
          'a.txt': [1],
        }),
      ),
      contains('no CSV'),
    );
  });

  test('reads a ZIP of them', () {
    final lists = readSongLists(
      'spotify_playlists.zip',
      writeZip({
        'saved_albums.csv': _bytes('Album Name\nX'),
        'empty.csv': _bytes(_exportify),
        'a/one.csv': _bytes('$_exportify\n${_row('u', 'T', 'A')}'),
        'two.csv': _bytes('$_exportify\n${_row('u', 'T', 'A')}'),
      }),
    );
    expect(lists.map((l) => l.name), ['one', 'two']);
  });
}
