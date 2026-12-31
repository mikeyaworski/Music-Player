import 'package:flutter/foundation.dart';

import 'core/library.dart';
import 'core/play_queue.dart';
import 'core/song.dart';
import 'player.dart';

/// Things to do on the device that plays. The names are sent to other devices,
/// so keep them.
enum Command {
  play,
  pause,
  next,
  previous,
  seek,
  shuffle,
  repeat,
  playFrom,
  shuffleAll,
  playNow,
  playNext,
  addToQueue,
  clearQueued,
  removeQueued,
  moveQueued,
  jumpToQueued,
  removeUpNext,
  moveUpNext,
  jumpToUpNext,
  clear,
  undoClear,
  volume,
  mute,
}

typedef SendCommand = void Function(Command command, [List<Object?> args]);

/// The player that the screens show and control: the one on this device, or
/// that on another one, of which this keeps a copy.
class Controls extends ChangeNotifier {
  final PlayerController here;
  final Library library;

  Controls(this.here, this.library) {
    here.addListener(_hereChanged);
  }

  /// Null while this device is the one that is controlled.
  SendCommand? _send;
  bool get elsewhere => _send != null;

  // The copy. Its queue has only what is still to come.
  PlayQueue _queue = PlayQueue();
  Song? _current;
  bool _playing = false;
  int _durationMs = 0;
  final ValueNotifier<int> _position = ValueNotifier(0);
  double? _volume;
  final _volumeSet = Stopwatch();

  void _hereChanged() {
    if (!elsewhere) notifyListeners();
  }

  /// Controls another device with [send] from now on, or this one again.
  void switchTo(SendCommand? send) {
    _send = send;
    _queue = PlayQueue();
    _current = null;
    _playing = false;
    _durationMs = _position.value = 0;
    _volume = null;
    notifyListeners();
  }

  // --------------------------------------------- what other devices tell

  /// What this device plays, for others to show.
  Map<String, dynamic> describe({required double? volume}) {
    final song = here.current;
    return {
      'song': here.queue.current == null
          ? null
          : {
              'path': here.queue.current,
              'title': song?.title ?? baseTitle(here.queue.current!),
              'artist': song?.artist ?? '',
              'album': song?.album ?? '',
            },
      'playing': here.playing,
      'positionMs': here.position.value,
      'durationMs': here.durationMs,
      'shuffle': here.queue.shuffle,
      'repeat': here.queue.repeat.name,
      'volume': volume,
    };
  }

  /// The songs to come are sent apart from the rest, as they are many and don't
  /// change as often. Nobody scrolls through thousands of them.
  static const _most = 500;
  Map<String, dynamic> describeQueue() {
    final q = here.queue;
    return {
      'queued': [...q.queued.take(_most)],
      'upNext': [
        for (var i = 0; i < q.upNextCount && i < _most; i++) q.upNextAt(i),
      ],
    };
  }

  /// Another device may write the path in a different way. One that isn't here
  /// could be anything, but may end up in a playlist, which has one per line.
  String _path(Object? path) =>
      library.find(path as String)?.path ??
      path.replaceAll(RegExp(r'[\x00-\x1f]'), ' ');

  List<String> _toCome = const [], _queued = const [];

  void showQueue(Map<String, dynamic> j) {
    _queued = [for (final p in j['queued'] as List) _path(p)];
    _toCome = [for (final p in j['upNext'] as List) _path(p)];
  }

  void show(Map<String, dynamic> j) {
    final song = j['song'] as Map<String, dynamic>?;
    final path = song == null ? null : _path(song['path']);
    _current = path == null
        ? null
        : library.find(path) ??
              Song(
                path: path,
                size: 0,
                modifiedMs: 0,
                title: song!['title'] as String,
                artist: song['artist'] as String,
                album: song['album'] as String,
              );
    _queue = PlayQueue()
      ..restore({
        'context': _toCome,
        'order': [for (var i = 0; i < _toCome.length; i++) i],
        'pos': -1,
        'queued': _queued,
        'current': path,
        'currentWasQueued': false,
        'shuffle': j['shuffle'],
        'repeat': j['repeat'],
      });
    _playing = j['playing'] as bool;
    _durationMs = j['durationMs'] as int;
    // Answers to earlier steps would make the slider jump while it is moved.
    if (!_volumeSet.isRunning || _volumeSet.elapsedMilliseconds > 400) {
      _volume = (j['volume'] as num?)?.toDouble();
    }
    // Last, as it tells its own listeners, who look at the rest too.
    _position.value = j['positionMs'] as int;
    notifyListeners();
  }

  void showPosition(int ms) => _position.value = ms;

  // ------------------------------------------------------ what is playing

  PlayQueue get queue => elsewhere ? _queue : here.queue;
  Song? get current => elsewhere ? _current : here.current;
  bool get hasSong => queue.current != null;
  bool get playing => elsewhere ? _playing : here.playing;
  int get durationMs => elsewhere ? _durationMs : here.durationMs;
  ValueListenable<int> get position => elsewhere ? _position : here.position;

  /// Of the other device; null if that has only its own buttons for it.
  double? get volumeElsewhere => _volume;

  // ------------------------------------------------------------- controls

  void _do(
    void Function() onThis,
    Command command, [
    List<Object?> args = const [],
  ]) {
    final send = _send;
    send == null ? onThis() : send(command, args);
  }

  static List<String> _paths(List<Song> songs) => [
    for (final s in songs) s.path,
  ];

  void play() => _do(here.play, Command.play);
  void pause() => _do(here.pause, Command.pause);
  void toggle() => playing ? pause() : play();
  void next() => _do(here.next, Command.next);
  void previous() => _do(here.previous, Command.previous);

  void seek(int ms) {
    if (elsewhere) _position.value = ms;
    _do(() => here.seek(ms), Command.seek, [ms]);
  }

  void seekBy(int ms) =>
      seek((position.value + ms).clamp(0, durationMs < 0 ? 0 : durationMs));

  void setShuffle(bool on) =>
      _do(() => here.setShuffle(on), Command.shuffle, [on]);
  void cycleRepeat() => _do(here.cycleRepeat, Command.repeat);

  void playFrom(List<Song> songs, int index) => _do(
    () => here.playFrom(songs, index),
    Command.playFrom,
    [_paths(songs), index],
  );

  /// Plays a whole list, from a random song if shuffle is on.
  void playAll(List<Song> songs) =>
      queue.shuffle ? shuffleAll(songs) : playFrom(songs, 0);

  void shuffleAll(List<Song> songs) =>
      _do(() => here.shuffleAll(songs), Command.shuffleAll, [_paths(songs)]);

  void playNow(Song song) => _do(() => here.playNow(song), Command.playNow, [
    _paths([song]),
  ]);
  void playNext(List<Song> songs) =>
      _do(() => here.playNext(songs), Command.playNext, [_paths(songs)]);
  void addToQueue(List<Song> songs) =>
      _do(() => here.addToQueue(songs), Command.addToQueue, [_paths(songs)]);

  // These have the song too, as the other device may have moved on meanwhile.
  void clearQueued() => _do(here.clearQueued, Command.clearQueued);
  void removeQueued(int i) => _do(
    () => here.removeQueued(i),
    Command.removeQueued,
    [queue.queued[i], i],
  );
  void moveQueued(int a, int b) => _do(
    () => here.moveQueued(a, b),
    Command.moveQueued,
    [queue.queued[a], a, b],
  );
  void jumpToQueued(int i) => _do(
    () => here.jumpToQueued(i),
    Command.jumpToQueued,
    [queue.queued[i], i],
  );
  void removeUpNext(int i) => _do(
    () => here.removeUpNext(i),
    Command.removeUpNext,
    [queue.upNextAt(i), i],
  );
  void moveUpNext(int a, int b) => _do(
    () => here.moveUpNext(a, b),
    Command.moveUpNext,
    [queue.upNextAt(a), a, b],
  );
  void jumpToUpNext(int i) => _do(
    () => here.jumpToUpNext(i),
    Command.jumpToUpNext,
    [queue.upNextAt(i), i],
  );

  /// Returns a function that undoes it, as [PlayerController.clear] does.
  VoidCallback clear() {
    final send = _send;
    if (send == null) return here.clear();
    send(Command.clear);
    return () => send(Command.undoClear);
  }

  void setVolumeElsewhere(double v) {
    _volume = v;
    _volumeSet
      ..reset()
      ..start();
    _send?.call(Command.volume, [v]);
    notifyListeners();
  }

  void toggleMuteElsewhere() => _send?.call(Command.mute);

  @override
  void dispose() {
    here.removeListener(_hereChanged);
    super.dispose();
  }
}
