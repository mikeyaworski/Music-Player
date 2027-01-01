import 'dart:async';

import 'package:flutter/foundation.dart';

import 'controls.dart';
import 'player.dart';
import 'remote.dart';

/// Shows what another device plays where the system shows this one's music, such
/// as a phone's lock screen, while that is controlled, and passes on what is
/// pressed there. What plays here gets there without this.
class SystemControls {
  final Controls controls;
  final Remote remote;
  SystemControls(this.controls, this.remote);

  PlayerController get _here => controls.here;

  Map<String, Object?>? _shown;

  /// How long ago the position in [_shown] was right.
  final _since = Stopwatch();
  Timer? _giveUp;
  bool _lost = false;

  /// Until then it may be a short interruption, which needn't show.
  static const patience = Duration(seconds: 15);

  void attach() {
    _here.engine.onElsewhere = _pressed;
    for (final l in [controls, remote, _here]) {
      l.addListener(_update);
    }
    controls.addListener(_followPosition);
    _followPosition();
  }

  ValueListenable<int>? _position;
  void _followPosition() {
    final now = controls.position;
    if (now == _position) return;
    _position?.removeListener(_update);
    _position = now..addListener(_update);
  }

  Timer? _correct;

  void _pressed(String what, Object? value) {
    final c = controls;
    if (!c.elsewhere) return;
    // The system may show already what the button should do. If it didn't, as the
    // other device is gone, say how things are.
    _correct?.cancel();
    _correct = Timer(const Duration(seconds: 2), () {
      if (_shown == null) return;
      _shown = const {};
      _update();
    });
    if (what == 'volume') {
      if (remote.connected) c.setVolumeElsewhere(value as double);
      return;
    }
    remote.whenConnected(switch (what) {
      'play' => c.play,
      'pause' => c.pause,
      'toggle' => c.toggle,
      'next' => c.next,
      'previous' => c.previous,
      'seek' => () => c.seek(value as int),
      _ => throw ArgumentError(what),
    });
  }

  void _update() {
    final c = controls, target = remote.target;
    if (target == null || remote.connected) {
      _giveUp?.cancel();
      _giveUp = null;
      _lost = false;
    } else {
      _giveUp ??= Timer(patience, () {
        _lost = true;
        _update();
      });
    }
    final song = c.current;
    // Music on this device itself needs the buttons more.
    if (target == null || song == null || _here.playing) {
      if (_shown != null) _show(null);
      return;
    }
    final hidden = _here.songHidden;
    final now = {
      // Only tells songs apart. A path has the song's name in it.
      'id': hidden ? '${song.path.hashCode}' : song.path,
      'title': hidden ? 'Music Player' : song.title,
      'artist': [
        if (!hidden && song.artist.isNotEmpty) song.artist,
        target.name,
      ].join(' · '),
      'album': hidden ? '' : song.album,
      'playing': c.playing && !_lost,
      'durationMs': c.durationMs,
      'volume': c.volumeElsewhere,
      'positionMs': c.position.value,
    };
    // The system counts on by itself, so only say so if it got it wrong.
    final before = _shown;
    if (before != null &&
        before.isNotEmpty &&
        now.keys.every((k) => k == 'positionMs' || now[k] == before[k])) {
      final counted = before['playing'] == true
          ? _since.elapsedMilliseconds
          : 0;
      final expected = (before['positionMs'] as int) + counted;
      if ((c.position.value - expected).abs() < 1500) return;
    }
    _show(now);
  }

  void _show(Map<String, Object?>? what) {
    _shown = what;
    _since
      ..reset()
      ..start();
    _here.engine.showElsewhere(what);
  }
}
