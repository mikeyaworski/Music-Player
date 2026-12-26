import 'dart:async';

import 'package:flutter/services.dart';

import 'app_model.dart';
import 'core/playlists.dart';
import 'core/song.dart';

/// Something in the car's lists: one that opens, or one that plays.
class CarItem {
  final String id, title, subtitle;
  final bool playable;
  const CarItem.list(this.id, this.title, [this.subtitle = ''])
    : playable = false;
  const CarItem.play(this.id, this.title, [this.subtitle = ''])
    : playable = true;

  Map<String, Object> toMap() => {
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'playable': playable,
  };
}

/// What Android Auto shows of the library, and plays when it is chosen there.
/// The other end is CarLibrary in Playback.kt.
///
/// The id of a list says what is in it, such as "playlist/Morning". That of a
/// song is the list, a line break and the path, so that the rest of the list
/// plays after it.
class CarBrowser {
  static const _channel = MethodChannel('music_player/car');
  static const root = 'root', _songs = 'songs', _playlists = 'playlists';
  static const _folder = 'folder/', _playlist = 'playlist/';
  static const _letter = 'letter/', _search = 'search/';

  /// In the place of a path.
  static const _shuffle = '?shuffle';

  /// Lists longer than this are split by the first letter, as a car only shows
  /// the start of very long ones.
  final int longest;

  final AppModel app;
  Timer? _changed;
  CarBrowser(this.app, {this.longest = 200});

  void attach() {
    _channel.setMethodCallHandler((call) async {
      final arg = call.arguments as String;
      switch (call.method) {
        case 'children':
          return [for (final i in children(arg)) i.toMap()];
        case 'search':
          return [for (final i in search(arg)) i.toMap()];
        case 'pick':
          pick(arg);
      }
      return null;
    });
    void changed() {
      _changed?.cancel();
      _changed = Timer(
        const Duration(seconds: 1),
        () => _channel.invokeMethod<void>('changed').ignore(),
      );
    }

    app.library.addListener(changed);
    app.playlists.addListener(changed);
    // Android Auto can start the app, and then waits for this.
    _channel.invokeMethod<void>('ready').ignore();
  }

  List<Song> get _sorted => sortSongs(app.library.songs, SortBy.title);

  static String _letterOf(Song s) {
    final first = s.titleKey.isEmpty ? '' : s.titleKey[0];
    return RegExp('[a-z]').hasMatch(first) ? first.toUpperCase() : '#';
  }

  /// The songs in a list, in the order they play.
  List<Song> songsIn(String list) {
    if (list == _songs) return _sorted;
    if (list.startsWith(_letter)) {
      final letter = list.substring(_letter.length);
      return [
        for (final s in _sorted)
          if (_letterOf(s) == letter) s,
      ];
    }
    if (list.startsWith(_playlist)) {
      final p = app.playlists.named(list.substring(_playlist.length));
      return [
        for (final e in p?.entries ?? const <PlaylistEntry>[])
          ?app.library.find(e.path),
      ];
    }
    if (list.startsWith(_search)) {
      final search = SongSearch(list.substring(_search.length));
      return [
        for (final s in _sorted)
          if (search.matches(s)) s,
      ];
    }
    return const [];
  }

  List<CarItem> _items(String list) {
    final songs = songsIn(list);
    return [
      if (songs.length > 1) CarItem.play('$list\n$_shuffle', 'Shuffle all'),
      for (final s in songs)
        CarItem.play('$list\n${s.path}', s.title, s.artist),
    ];
  }

  CarItem _listOf(Playlist p) {
    final list = '$_playlist${p.name}', n = songsIn(list).length;
    return CarItem.list(list, p.name, n == 1 ? '1 song' : '$n songs');
  }

  List<CarItem> children(String id) {
    final store = app.playlists;
    if (id == root) {
      return const [
        CarItem.list(_playlists, 'Playlists'),
        CarItem.list(_songs, 'Songs'),
      ];
    }
    if (id == _playlists) {
      return [
        for (final item in store.top)
          if (item is Playlist)
            _listOf(item)
          else if (store.inFolder('$item').length case final n when n > 0)
            CarItem.list(
              '$_folder$item',
              '$item',
              n == 1 ? '1 playlist' : '$n playlists',
            ),
      ];
    }
    if (id.startsWith(_folder)) {
      return [
        for (final p in store.inFolder(id.substring(_folder.length)))
          _listOf(p),
      ];
    }
    if (id == _songs && app.library.songs.length > longest) {
      final letters = {for (final s in _sorted) _letterOf(s)};
      return [
        const CarItem.play('$_songs\n$_shuffle', 'Shuffle all'),
        for (final l in letters.toList()..sort()) CarItem.list('$_letter$l', l),
      ];
    }
    return _items(id);
  }

  /// Playlists with that name, and songs.
  List<CarItem> search(String text) {
    if (text.trim().isEmpty) return const [];
    final wanted = PlaylistSearch(text);
    return [
      for (final p in app.playlists.playlists)
        if (wanted.matches(p.name)) _listOf(p),
      for (final i in _items('$_search$text').take(longest))
        if (!i.id.endsWith('\n$_shuffle')) i,
    ];
  }

  /// Plays a song, or for what was asked for by voice, whatever fits best.
  void pick(String id) {
    final at = id.indexOf('\n');
    if (at >= 0) {
      final songs = songsIn(id.substring(0, at)), path = id.substring(at + 1);
      if (path == _shuffle) return app.player.shuffleAll(songs);
      final i = songs.indexWhere((s) => s.path == path);
      if (i >= 0) app.player.playFrom(songs, i);
      return;
    }
    var list = id;
    if (id.startsWith(_search)) {
      final text = id.substring(_search.length).trim();
      // "Play some music" has no words to look for.
      if (text.isEmpty) return app.player.play();
      final named = app.playlists.playlists.where(
        (p) => fold(p.name) == fold(text),
      );
      if (named.isNotEmpty) list = '$_playlist${named.first.name}';
    }
    final songs = songsIn(list);
    if (songs.isNotEmpty) app.player.playAll(songs);
  }
}
