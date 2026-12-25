import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/core/song.dart';

void main() {
  test('searches everything, or only the artist', () {
    final songs = [
      for (final (title, artist) in [
        ('Bohemian Rhapsody', 'Queen'), ('Dancing Queen', 'ABBA'), //
        ('Under Pressure', 'Queen, David Bowie'), ('No One Knows', 'Queens'),
        ('Lost', 'Drake feat. Queen'), ('Eat It', '"Weird Al" Yankovic'),
        ('Hello', 'Tyler, The Creator'), ('Jóga', 'Björk'), ('Unknown', ''),
      ])
        Song(path: '$title.m4a', title: title, artist: artist),
    ];
    List<String> find(String query) => [
      for (final s in songs)
        if (SongSearch(query).matches(s)) s.title,
    ];
    expect(find('queen'), hasLength(5));
    expect(find('queen dancing'), ['Dancing Queen']);
    expect(find(SongSearch.forArtist('Queen')), [
      'Bohemian Rhapsody', 'Under Pressure', 'Lost', //
    ]);
    expect(find('artist: quee'), hasLength(4));
    expect(find('Artist:"bjork"'), ['Jóga']);
    for (final s in songs.where((s) => s.artist.isNotEmpty)) {
      expect(find(SongSearch.forArtist(s.artist)), contains(s.title));
    }
    expect(find(''), hasLength(songs.length));
    expect(find('artist:'), hasLength(songs.length));
  });
}
