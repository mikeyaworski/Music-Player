import 'dart:math';

enum LoopMode { off, all, one }

/// Decides what plays next. Songs you queue yourself play before the rest of
/// the list you started from, like in Spotify. Pure logic, no audio.
class PlayQueue {
  /// The list playback was started from (all songs, a search, a playlist).
  List<String> _context = [];

  /// Indexes into [_context] in play order; [_pos] is where we are.
  List<int> _order = [];
  int _pos = -1;

  final List<String> _queued = [];
  String? current;
  bool _currentWasQueued = false;
  bool shuffle = false;
  LoopMode repeat = LoopMode.off;

  /// Whether a song can be played on this device; others are skipped.
  bool Function(String path) playable = (_) => true;
  final Random _random;
  PlayQueue([Random? random]) : _random = random ?? Random();

  List<String> get queued => List.unmodifiable(_queued);
  int get upNextCount => max(0, _order.length - _pos - 1);
  String upNextAt(int i) => _context[_order[_pos + 1 + i]];

  void playFrom(List<String> songs, int start) {
    _context = [...songs];
    _order = List.generate(songs.length, (i) => i);
    _pos = start;
    if (shuffle) _shuffleAround(start);
    current = songs[start];
    _currentWasQueued = false;
  }

  void _shuffleAround(int first) {
    final rest = List.generate(_context.length, (i) => i)..remove(first);
    rest.shuffle(_random);
    _order = [if (first >= 0) first, ...rest];
    _pos = first >= 0 ? 0 : -1;
  }

  void setShuffle(bool on) {
    if (on == shuffle) return;
    shuffle = on;
    final at = _pos >= 0 && _pos < _order.length ? _order[_pos] : -1;
    if (on) {
      _shuffleAround(at);
    } else {
      _order = List.generate(_context.length, (i) => i);
      _pos = at;
    }
  }

  void addToQueue(Iterable<String> songs) => _queued.addAll(songs);
  void playNext(Iterable<String> songs) => _queued.insertAll(0, songs);
  void removeQueued(int i) => _queued.removeAt(i);
  void moveQueued(int from, int to) =>
      _queued.insert(to, _queued.removeAt(from));
  void clearQueued() => _queued.clear();

  /// Leaves nothing to play. Shuffle and repeat stay as they are.
  void clear() {
    _context = [];
    _order = [];
    _pos = -1;
    _queued.clear();
    current = null;
    _currentWasQueued = false;
  }

  /// Puts [to] everywhere that [from] is.
  void replace(String from, String to) {
    String swap(String path) => path == from ? to : path;
    _context = [..._context.map(swap)];
    _queued.setAll(0, [..._queued.map(swap)]);
    if (current == from) current = to;
  }

  /// Takes a song out of everything that is still to come.
  void drop(String path) {
    _queued.removeWhere((p) => p == path);
    for (var i = _order.length - 1; i > _pos; i--) {
      if (_context[_order[i]] == path) _order.removeAt(i);
    }
  }

  void removeUpNext(int i) => _order.removeAt(_pos + 1 + i);
  void moveUpNext(int from, int to) =>
      _order.insert(_pos + 1 + to, _order.removeAt(_pos + 1 + from));

  int? _nextPos() {
    for (var i = _pos + 1; i < _order.length; i++) {
      if (playable(_context[_order[i]])) return i;
    }
    if (repeat != LoopMode.off) {
      for (var i = 0; i <= _pos && i < _order.length; i++) {
        if (playable(_context[_order[i]])) return i;
      }
    }
    return null;
  }

  /// What plays next. [auto] means the song ended by itself, which is the only
  /// time "repeat one" applies; the Next button always moves on.
  String? peekNext({bool auto = true}) {
    if (auto && repeat == LoopMode.one && current != null) return current;
    final q = _queued.where(playable).firstOrNull;
    if (q != null) return q;
    final p = _nextPos();
    return p == null ? null : _context[_order[p]];
  }

  /// Moves to the next song and returns it, or null at the end.
  String? advance({bool auto = true}) {
    if (auto && repeat == LoopMode.one && current != null) return current;
    final q = _queued.indexWhere(playable);
    if (q >= 0) {
      current = _queued[q];
      _queued.removeRange(0, q + 1);
      _currentWasQueued = true;
      return current;
    }
    final p = _nextPos();
    if (p == null) return null;
    _pos = p;
    _currentWasQueued = false;
    return current = _context[_order[p]];
  }

  /// Steps back through the list; from a queued song, back to where it cut in.
  String? previous() {
    var i = _currentWasQueued ? _pos : _pos - 1;
    for (; i >= 0 && i < _order.length; i--) {
      if (playable(_context[_order[i]])) {
        _pos = i;
        _currentWasQueued = false;
        return current = _context[_order[i]];
      }
    }
    return null;
  }

  /// Plays a queued song now, dropping the ones ahead of it.
  void jumpToQueued(int i) {
    current = _queued[i];
    _queued.removeRange(0, i + 1);
    _currentWasQueued = true;
  }

  void jumpToUpNext(int i) {
    _pos += 1 + i;
    current = _context[_order[_pos]];
    _currentWasQueued = false;
  }

  Map<String, dynamic> toJson() => {
    'context': _context,
    'order': _order,
    'pos': _pos,
    'queued': [..._queued],
    'current': current,
    'currentWasQueued': _currentWasQueued,
    'shuffle': shuffle,
    'repeat': repeat.name,
  };

  void restore(Map<String, dynamic> j) {
    final context = (j['context'] as List).cast<String>();
    final order = (j['order'] as List).cast<int>();
    final pos = j['pos'] as int;
    if (order.any((i) => i < 0 || i >= context.length) ||
        pos < -1 ||
        pos >= max(1, order.length)) {
      throw const FormatException('Damaged queue');
    }
    _context = [...context];
    _order = [...order];
    _pos = pos;
    _queued
      ..clear()
      ..addAll((j['queued'] as List).cast<String>());
    current = j['current'] as String?;
    _currentWasQueued = j['currentWasQueued'] as bool;
    shuffle = j['shuffle'] as bool;
    repeat = LoopMode.values.byName(j['repeat'] as String);
  }
}
