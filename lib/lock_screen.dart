import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'controls.dart';
import 'player.dart';
import 'remote.dart';

/// Puts what another device plays on this phone's lock screen while that is
/// controlled, and passes on what is pressed there. See Elsewhere.kt. What the
/// phone plays itself gets there without this.
class LockScreen {
  static const channel = MethodChannel('music_player/elsewhere');

  final Controls controls;
  final Remote remote;
  LockScreen(this.controls, this.remote);

  PlayerController get _here => controls.here;

  Map<String, Object?>? _shown;

  /// How long ago the position in [_shown] was right.
  final _since = Stopwatch();
  Timer? _giveUp;
  bool _lost = false;

  /// Until then it may be a short interruption, which needn't show.
  static const patience = Duration(seconds: 15);

  void attach() {
    channel.setMethodCallHandler((call) async => _pressed(call));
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

  void _pressed(MethodCall call) {
    final c = controls;
    if (!c.elsewhere) return;
    // The lock screen already shows what the button should do. If it didn't,
    // because the other device is gone, say how things are.
    _correct?.cancel();
    _correct = Timer(const Duration(seconds: 2), () {
      if (_shown == null) return;
      _shown = const {};
      _update();
    });
    if (call.method == 'volume') {
      if (remote.connected) c.setVolumeElsewhere(call.arguments as double);
      return;
    }
    remote.whenConnected(switch (call.method) {
      'play' => c.play,
      'pause' => c.pause,
      'next' => c.next,
      'previous' => c.previous,
      'seek' => () => c.seek(call.arguments as int),
      _ => throw MissingPluginException(),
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
    // Music on the phone itself needs the buttons more.
    if (target == null || song == null || _here.playing) {
      if (_shown != null) _show(null);
      return;
    }
    final now = {
      'id': song.path,
      'title': song.title,
      'artist': [
        if (song.artist.isNotEmpty) song.artist,
        target.name,
      ].join(' · '),
      'album': song.album,
      'playing': c.playing && !_lost,
      'durationMs': c.durationMs,
      'volume': c.volumeElsewhere,
      'positionMs': c.position.value,
    };
    // The phone counts on by itself, so only say so if it got it wrong.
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
    channel.invokeMethod<void>('show', what).ignore();
  }
}
