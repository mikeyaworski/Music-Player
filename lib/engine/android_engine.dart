import 'package:flutter/services.dart';

import 'audio_engine.dart';

/// Plays through Android's Media3 player; see Playback.kt.
class AndroidEngine extends AudioEngine {
  static const _channel = MethodChannel('music_player/player');

  AndroidEngine() {
    _channel.setMethodCallHandler((call) async {
      final event = switch (call.method) {
        'advanced' => Advanced(call.arguments as String),
        'completed' => Completed(),
        'failed' => PlaybackFailed(),
        'playing' => PlayingChanged(call.arguments as bool),
        'position' => PositionChanged(call.arguments as int),
        'duration' => DurationChanged(call.arguments as int),
        'skip' => SkipPressed(call.arguments as bool),
        _ => null,
      };
      if (event != null) onEvent(event);
    });
  }

  static Map<String, Object> _map(Track t) => {
    'id': t.id,
    'file': t.file,
    'title': t.title,
    'artist': t.artist,
    'album': t.album,
    'gainDb': t.gainDb,
  };

  void _send(String method, [Object? args]) =>
      _channel.invokeMethod<void>(method, args).ignore();

  @override
  void open(Track track, {required bool play, int startMs = 0}) =>
      _send('open', {'track': _map(track), 'play': play, 'startMs': startMs});
  @override
  void setNext(Track? track) =>
      _send('setNext', track == null ? null : _map(track));
  @override
  void play() => _send('play');
  @override
  void pause() => _send('pause');
  @override
  void seek(int ms) => _send('seek', ms);
  @override
  void setGain(double db) => _send('setGain', db);
}

/// See LoudnessMeter.kt.
class AndroidLoudnessMeter extends LoudnessMeter {
  static const _channel = MethodChannel('music_player/loudness');

  @override
  Future<LoudnessReading?> measure(String file) async {
    final r = await _channel.invokeListMethod<double>('measure', file);
    return r == null ? null : (lufs: r[0], peakDb: r[1]);
  }
}
