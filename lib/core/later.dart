import 'song.dart';
import 'synced_file.dart';

/// Songs to download some other time, as the user typed them: a text file with
/// one per line. It syncs, so a song noted on the phone turns up on the
/// computer.
class LaterList extends SyncedFile {
  static const _name = 'download-later';
  static const fileName = '$_name.txt';
  LaterList() : super(_name);

  List<String> songs = const [];

  @override
  void show(List<String> lines) => songs = lines;

  @override
  bool merge(List<String> lines, List<String> other) {
    final have = {for (final l in lines) l.toLowerCase()}, n = lines.length;
    lines.addAll(other.where((l) => have.add(l.toLowerCase())));
    return lines.length > n;
  }

  static String _tidy(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  bool hasAll(Iterable<String> wanted) {
    final have = {for (final s in songs) s.toLowerCase()};
    return wanted.every((s) => have.contains(_tidy(s).toLowerCase()));
  }

  /// Returns false if they were all on the list already.
  bool add(Iterable<String> more) {
    final list = read();
    final added = merge(list, [
      for (final s in more)
        if (s.trim().isNotEmpty) _tidy(s),
    ]);
    if (added) write(list);
    reload();
    return added;
  }

  void remove(String song) {
    final list = read();
    if (list.remove(song)) write(list);
    reload();
  }
}

/// Finds songs in the library that somebody typed from memory: the whole title
/// has to be there, and any other words have to fit the artist or album.
class SongFinder {
  final List<
    ({Song song, Set<String> title, Set<String> artist, Set<String> all})
  >
  _songs;

  SongFinder(Iterable<Song> songs)
    : _songs = [for (final s in songs) _known(s)];

  static ({Song song, Set<String> title, Set<String> artist, Set<String> all})
  _known(Song s) {
    var title = s.title, artist = s.artist;
    final dash = title.indexOf(' - ');
    if (artist.isEmpty && dash > 0) {
      artist = title.substring(0, dash);
      title = title.substring(dash + 3);
    }
    // "(feat. X)" and " - 2011 Remaster" aren't what people remember.
    final short = title
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
        .replaceAll(
          RegExp(
            r'\s-\s.*(remaster|version|edit|mix|live).*$',
            caseSensitive: false,
          ),
          '',
        );
    final main = artist.split(RegExp(r',|&|;|/|\s(?:feat|ft|x)\b')).first;
    return (
      song: s,
      title: words(words(short).isEmpty ? title : short),
      artist: words(main),
      all: words('${s.title} ${s.artist} ${s.album}'),
    );
  }

  static const _filler = {
    'a', 'an', 'and', 'the', 'by', 'from', 'feat', 'ft', 'song', 'music', //
    'official', 'video', 'audio', 'lyric', 'lyrics', 'hd', 'hq',
  };

  /// The words that tell a name from others, without accents.
  static Set<String> words(String s) {
    final all = fold(s)
        .replaceAll(RegExp("['\u2019]"), '')
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.isNotEmpty)
        .toSet();
    final telling = all.difference(_filler);
    return telling.isEmpty ? all : telling; // There is a song called "Song".
  }

  Song? find(String typed) {
    final wanted = words(typed);
    if (wanted.isEmpty) return null;
    for (final s in _songs) {
      if (s.title.isEmpty || !wanted.containsAll(s.title)) continue;
      if (s.all.containsAll(wanted) ||
          s.artist.isNotEmpty && wanted.containsAll(s.artist)) {
        return s.song;
      }
    }
    return null;
  }
}
