import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'core/files.dart';
import 'core/library.dart';
import 'core/loudness.dart';
import 'core/play_queue.dart';
import 'core/song.dart';
import 'engine/audio_engine.dart';

/// Connects the queue to the audio engine and remembers both across restarts.
class PlayerController extends ChangeNotifier {
  final AudioEngine engine;
  final Library library;
  final Loudness? loudness;
  final File _saveFile;
  final PlayQueue queue;
  void Function(String message) onMessage = (_) {};

  bool playing = false;
  int durationMs = 0;

  /// Separate from the main notifier, as it changes several times a second.
  final ValueNotifier<int> position = ValueNotifier(0);

  /// Nothing is loaded in the engine: just started, or the list ran out.
  bool _ended = true;
  int _failures = 0;
  Timer? _saveTimer;
  DateTime _savedAt = DateTime.now();

  PlayerController(
    this.engine,
    this.library,
    String dataDir, {
    PlayQueue? queue,
    this.loudness,
  }) : _saveFile = File(joinPath(dataDir, 'queue.json')),
       queue = queue ?? PlayQueue() {
    this.queue.playable = (p) => library.find(p) != null;
    engine.onEvent = _onEvent;
    loudness?.wanted = _upcoming;
    loudness?.onMeasured = _measured;
  }

  /// Whether the system may only show the buttons, and not which song it is.
  bool get songHidden => _songHidden;
  bool _songHidden = false;
  set songHidden(bool hide) {
    _songHidden = hide;
    engine.hideSong(hide);
    notifyListeners();
  }

  Song? get current {
    final path = queue.current;
    return path == null ? null : library.find(path);
  }

  bool get hasSong => queue.current != null;

  /// Loads the last session, paused where it stopped.
  void restore() {
    try {
      final j =
          jsonDecode(_saveFile.readAsStringSync()) as Map<String, dynamic>;
      queue.restore(j['queue'] as Map<String, dynamic>);
      if (current != null) {
        final at = j['positionMs'] as int;
        _start(play: false, startMs: at);
        position.value = at;
      }
    } catch (_) {
      // No saved session, or a damaged one: start with an empty queue.
    }
    notifyListeners();
  }

  // ------------------------------------------------------------- controls

  void playFrom(List<Song> songs, int index) {
    queue.playFrom([for (final s in songs) s.path], index);
    _failures = 0;
    _start();
  }

  /// Plays a whole list, from a random song if shuffle is on.
  void playAll(List<Song> songs) =>
      queue.shuffle ? shuffleAll(songs) : playFrom(songs, 0);

  void shuffleAll(List<Song> songs) {
    if (songs.isEmpty) return;
    queue.shuffle = true;
    playFrom(songs, DateTime.now().microsecondsSinceEpoch % songs.length);
  }

  void toggle() => playing ? pause() : play();
  void pause() => engine.pause();

  void play() {
    if (!_ended) return engine.play();
    // Carry on with anything added since the list ran out; else start again.
    if (current == null || queue.queued.isNotEmpty) queue.advance(auto: false);
    if (current != null) _start();
  }

  void next() {
    if (queue.advance(auto: false) != null) _start(play: playing || _ended);
  }

  void previous() {
    if (position.value > 3000 || queue.previous() == null) {
      return _ended ? play() : seek(0);
    }
    _start(play: playing || _ended);
  }

  void seek(int ms) {
    if (_ended) return;
    position.value = ms;
    engine.seek(ms);
    _saveSoon();
  }

  void seekBy(int ms) =>
      seek((position.value + ms).clamp(0, max(0, durationMs)));

  void setShuffle(bool on) => _changed(() => queue.setShuffle(on));
  void cycleRepeat() => _changed(
    () => queue.repeat =
        LoopMode.values[(queue.repeat.index + 1) % LoopMode.values.length],
  );

  void addToQueue(List<Song> songs) {
    _changed(() => queue.addToQueue([for (final s in songs) s.path]));
    onMessage(
      songs.length == 1
          ? 'Added to queue'
          : 'Added ${songs.length} songs to queue',
    );
  }

  void playNext(List<Song> songs) {
    _changed(() => queue.playNext([for (final s in songs) s.path]));
    onMessage(
      songs.length == 1 ? 'Playing next' : 'Playing ${songs.length} songs next',
    );
  }

  /// Plays [song] now. What was to come still comes after it.
  void playNow(Song song) {
    queue
      ..playNext([song.path])
      ..jumpToQueued(0);
    _failures = 0;
    _start();
  }

  /// Puts [to] in the place of [from] in the queue, also if that is playing.
  void replace(Song from, Song to) {
    final playingIt = current?.path == from.path;
    queue.replace(from.path, to.path);
    playingIt && !_ended ? _start(play: playing) : libraryChanged();
  }

  /// Lets go of [song], whose file is about to be deleted.
  void drop(Song song) {
    queue.drop(song.path);
    if (current?.path != song.path) return libraryChanged();
    final next = queue.advance(auto: false);
    if (next == null || next == song.path) {
      clear();
    } else {
      _start(play: playing);
    }
  }

  void removeQueued(int i) => _changed(() => queue.removeQueued(i));
  void moveQueued(int a, int b) => _changed(() => queue.moveQueued(a, b));
  void clearQueued() => _changed(queue.clearQueued);
  void removeUpNext(int i) => _changed(() => queue.removeUpNext(i));
  void moveUpNext(int a, int b) => _changed(() => queue.moveUpNext(a, b));

  void jumpToQueued(int i) {
    if (library.find(queue.queued[i]) == null) return;
    queue.jumpToQueued(i);
    _start();
  }

  void jumpToUpNext(int i) {
    if (library.find(queue.upNextAt(i)) == null) return;
    queue.jumpToUpNext(i);
    _start();
  }

  /// Stops, and forgets the song and everything that would come after it.
  /// Returns a function that brings it all back, paused, unless something else
  /// was started or queued since.
  VoidCallback clear() {
    final before = queue.toJson();
    final at = position.value;
    engine.stop();
    queue.clear();
    _loaded = _preloaded = null;
    _failures = 0;
    durationMs = 0;
    _finish();
    save();
    return () {
      if (hasSong || queue.queued.isNotEmpty) return;
      queue.restore(before);
      _start(play: false, startMs: at);
      notifyListeners();
      _saveSoon();
    };
  }

  /// Call when the library has the new title, artist or album of a song.
  void retagged(String path) {
    final song = current;
    if (!_ended && song?.path == path) {
      if (!engine.retagged(_loaded = _track(song!))) {
        return _start(play: playing, startMs: position.value);
      }
    }
    libraryChanged();
  }

  /// Call when the library changed: the preloaded song may be gone.
  void libraryChanged() => _changed(() {});

  // ------------------------------------------------------------- internals

  Track _track(Song s) {
    final part = loudness?.partOf(s);
    return Track(
      s.path,
      library.absolute(s),
      s.title,
      s.artist,
      s.album,
      loudness?.gainFor(s) ?? 0,
      fromMs: part?.from ?? 0,
      toMs: part?.to ?? 0,
    );
  }

  int _lengthOf(Song s) => loudness?.lengthOf(s) ?? s.durationMs;

  /// What the engine was given: the song that plays, and the one after it.
  Track? _loaded, _preloaded;

  /// Songs to measure first: this one and the next few.
  Iterable<Song> _upcoming() sync* {
    final paths = [
      ?queue.current,
      ?queue.peekNext(),
      ...queue.queued.take(5),
      for (var i = 0; i < queue.upNextCount && i < 5; i++) queue.upNextAt(i),
    ];
    for (final p in paths) {
      final song = library.find(p);
      if (song != null) yield song;
    }
  }

  void _measured(Song song) {
    if (_ended) return;
    // Right at the start a correction is barely noticeable. Later it would be
    // a sudden jump, so then it waits until the song is next played.
    if (song.path == current?.path) {
      final from = loudness!.partOf(song).from;
      if (_loaded!.fromMs == 0 && position.value < from) {
        return _start(play: playing); // Still in the silence: skip it.
      }
      if (position.value < 4000) engine.setGain(loudness!.gainFor(song));
    }
    if (song.path == queue.peekNext()) _preloadNext();
  }

  /// Applies turning normalization on or off to what is playing.
  void normalizationChanged() {
    final song = current;
    if (_ended || song == null) return;
    engine.setGain(loudness!.gainFor(song));
    _preloadNext();
  }

  /// Applies skipping silence, or no longer doing so, to what is playing.
  void silenceChanged() {
    final song = current;
    if (_ended || song == null) return notifyListeners();
    final at = position.value + _loaded!.fromMs;
    final length = _lengthOf(song);
    var to = at - loudness!.partOf(song).from;
    if (to < 0 || length > 0 && to >= length) to = 0;
    _start(play: playing, startMs: to);
  }

  void _start({bool play = true, int startMs = 0}) {
    final song = current;
    if (song == null) return;
    _ended = false;
    position.value = startMs;
    durationMs = _lengthOf(song);
    engine.open(_loaded = _track(song), play: play, startMs: startMs);
    _preloadNext();
    notifyListeners();
    _saveSoon();
  }

  void _preloadNext() {
    final path = queue.peekNext();
    final song = path == null ? null : library.find(path);
    engine.setNext(_preloaded = song == null ? null : _track(song));
    loudness?.poke();
  }

  void _changed(void Function() change) {
    change();
    if (!_ended) _preloadNext();
    notifyListeners();
    _saveSoon();
  }

  void _onEvent(EngineEvent e) {
    switch (e) {
      case Advanced(:final id):
        final expected = queue.advance();
        final song = expected == null ? null : library.find(expected);
        if (song == null) return _finish();
        // The queue changed at the very moment of the change-over.
        if (song.path != id) return _start();
        position.value = 0;
        _loaded = _preloaded;
        durationMs = _lengthOf(song);
        _preloadNext();
        notifyListeners();
        _saveSoon();
      case Completed():
        _finish();
      case PlaybackFailed():
        onMessage('Couldn\'t play ${current?.title ?? 'this song'}');
        // Don't race through the whole library if, say, a drive is unplugged.
        if (++_failures >= 5) {
          engine.pause();
          onMessage('Stopped: several songs in a row couldn\'t be played');
          _failures = 0;
        }
      case PlayingChanged(playing: final now):
        if (now == playing) return;
        playing = now && !_ended;
        notifyListeners();
        if (!playing) save();
      case PositionChanged(:final ms):
        if (_ended) return;
        if (ms > 0) _failures = 0;
        position.value = ms;
        if (DateTime.now().difference(_savedAt).inSeconds >= 10) save();
      case DurationChanged(:final ms):
        if (ms <= 0 || ms == durationMs || _ended) return;
        durationMs = ms;
        notifyListeners();
      case TogglePressed():
        toggle();
      case SkipPressed(:final forward):
        forward ? next() : previous();
    }
  }

  void _finish() {
    _ended = true;
    playing = false;
    position.value = 0;
    notifyListeners();
    _saveSoon();
  }

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), save);
  }

  void save() {
    _saveTimer?.cancel();
    _savedAt = DateTime.now();
    try {
      writeAtomically(
        _saveFile,
        jsonEncode({'queue': queue.toJson(), 'positionMs': position.value}),
      );
    } on FileSystemException {
      // Losing the resume point isn't worth interrupting the music for.
    }
  }
}
