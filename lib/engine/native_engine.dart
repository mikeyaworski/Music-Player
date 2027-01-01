import 'dart:io';

import 'package:flutter/services.dart';

import 'audio_engine.dart';

/// Plays through the system: Media3 on Android (Playback.kt), AVAudioEngine on
/// macOS (Player.swift).
class NativeEngine extends AudioEngine {
  static const _channel = MethodChannel('music_player/player');

  /// See Elsewhere.kt and Player.swift.
  static const _elsewhere = MethodChannel('music_player/elsewhere');

  NativeEngine() {
    _elsewhere.setMethodCallHandler(
      (call) async => onElsewhere(call.method, call.arguments),
    );
    _channel.setMethodCallHandler((call) async {
      final event = switch (call.method) {
        'advanced' => Advanced(call.arguments as String),
        'completed' => Completed(),
        'failed' => PlaybackFailed(),
        'playing' => PlayingChanged(call.arguments as bool),
        'position' => PositionChanged(call.arguments as int),
        'duration' => DurationChanged(call.arguments as int),
        'skip' => SkipPressed(call.arguments as bool),
        'toggle' => TogglePressed(),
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
    'fromMs': t.fromMs,
    'toMs': t.toMs,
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
  void stop() => _send('stop');
  @override
  void seek(int ms) => _send('seek', ms);
  @override
  void setGain(double db) => _send('setGain', db);

  @override
  void showElsewhere(Map<String, Object?>? song) =>
      _elsewhere.invokeMethod<void>('show', song).ignore();

  @override
  void hideSong(bool hide) => _send('hideSong', hide);

  /// A phone has its own volume buttons.
  @override
  void setVolume(double volume) {
    if (!Platform.isAndroid) _send('setVolume', volume);
  }
}

/// See LoudnessMeter.kt and LoudnessMeter.swift.
class NativeLoudnessMeter extends LoudnessMeter {
  static const _channel = MethodChannel('music_player/loudness');

  @override
  Future<LoudnessReading?> measure(String file) async {
    final r = await _channel.invokeListMethod<double>('measure', file);
    if (r == null) return null;
    return (
      lufs: r[0],
      peakDb: r[1],
      soundFromMs: r[2].round(),
      soundToMs: r[3].round(),
    );
  }
}
