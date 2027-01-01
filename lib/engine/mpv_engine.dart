import 'dart:ffi';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import 'audio_engine.dart';
import 'mpv.dart';

/// Plays through libmpv, and shows the song in Windows' media controls.
class MpvEngine extends AudioEngine {
  static const _windows = MethodChannel('music_player/windows');

  final Mpv _mpv;
  late final Pointer<Void> _handle;
  late final NativeCallable<Void Function(Pointer<Void>)> _wakeup;
  Track? _current, _next;
  bool _loading = false, _movingOn = false, _playing = false;
  int _lastPosition = -1000;

  MpvEngine(String library, {bool silent = false})
    : _mpv = Mpv(DynamicLibrary.open(library)) {
    _handle = _mpv.start({
      'gapless-audio': 'weak',
      'prefetch-playlist': 'yes',
      'audio-client-name': 'Music Player',
      // Room for the largest boost that volume normalization may ask for.
      'volume-gain-max': '12',
      'volume-gain-min': '-60',
      if (silent) 'ao': 'null', // For tests.
    });
    _mpv.watch(_handle, 'time-pos', mpvFormatDouble);
    _mpv.watch(_handle, 'duration', mpvFormatDouble);
    _mpv.watch(_handle, 'pause', mpvFormatFlag);
    _wakeup = NativeCallable.listener((Pointer<Void> _) => _drain());
    _mpv.setWakeup(_handle, _wakeup.nativeFunction, nullptr);
    _windows.setMethodCallHandler((call) async {
      if (_elsewhere != null) {
        return onElsewhere(call.arguments as String, null);
      }
      switch (call.arguments) {
        case 'play':
          play();
        case 'pause':
          pause();
        case 'toggle':
          onEvent(TogglePressed());
        case 'next':
          onEvent(SkipPressed(true));
        case 'previous':
          onEvent(SkipPressed(false));
      }
    });
  }

  void _command(List<String> args) => _mpv.command(_handle, args);

  void _drain() {
    while (true) {
      final e = _mpv.waitEvent(_handle, 0).ref;
      if (e.id == mpvEventNone) return;
      switch (e.id) {
        case mpvEventStartFile:
          if (_movingOn) {
            _movingOn = false;
            final file = _mpv.get(_handle, 'path');
            final arrived = _next?.file == file ? _next : null;
            _current = arrived;
            _next = null;
            _loading = true;
            onEvent(Advanced(arrived?.id ?? ''));
            _showNowPlaying();
          }
        case mpvEventFileLoaded:
          _loading = false;
        case mpvEventEndFile:
          final reason = e.data.cast<MpvEndFile>().ref.reason;
          if (reason != mpvEndEof && reason != mpvEndError) break;
          if (reason == mpvEndError) onEvent(PlaybackFailed());
          if (_next != null) {
            _movingOn = true;
          } else {
            _current = null;
            onEvent(Completed());
          }
        case mpvEventProperty:
          _property(e.data.cast<MpvProperty>().ref);
      }
    }
  }

  void _property(MpvProperty p) {
    if (p.data == nullptr) return;
    switch (p.name.toDartString()) {
      case 'time-pos':
        if (_loading || _current == null) return;
        final ms = max(
          0,
          (p.data.cast<Double>().value * 1000).round() - _current!.fromMs,
        );
        if ((ms - _lastPosition).abs() < 200) return;
        _lastPosition = ms;
        onEvent(PositionChanged(ms));
      case 'duration':
        final t = _current;
        if (t == null) return;
        final all = (p.data.cast<Double>().value * 1000).round();
        final to = t.toMs > 0 ? min(t.toMs, all) : all;
        onEvent(DurationChanged(to - t.fromMs));
      case 'pause':
        _playing = p.data.cast<Int32>().value == 0;
        onEvent(PlayingChanged(_playing && _current != null));
        _showNowPlaying();
    }
  }

  /// The song of another device, while that is shown.
  Map<String, Object?>? _elsewhere;

  @override
  void showElsewhere(Map<String, Object?>? song) {
    const shown = ['title', 'artist', 'album', 'playing'];
    final before = _elsewhere;
    _elsewhere = song;
    // It would flicker with every change of the position or volume.
    if (before != null &&
        song != null &&
        shown.every((k) => before[k] == song[k])) {
      return;
    }
    _showNowPlaying();
  }

  bool _hideSong = false;

  @override
  void hideSong(bool hide) {
    _hideSong = hide;
    _showNowPlaying();
  }

  void _showNowPlaying() {
    if (_elsewhere case final song?) {
      _windows.invokeMethod<void>('nowPlaying', {
        'title': song['title'],
        'artist': song['artist'],
        'album': song['album'],
        'playing': song['playing'],
      }).ignore();
      return;
    }
    final t = _current;
    _windows.invokeMethod<void>('nowPlaying', {
      // Without a title there would be no buttons either.
      'title': t == null
          ? ''
          : _hideSong
          ? 'Music Player'
          : t.title,
      'artist': _hideSong ? '' : t?.artist ?? '',
      'album': _hideSong ? '' : t?.album ?? '',
      'playing': _playing && t != null,
    }).ignore();
  }

  @override
  void open(Track track, {required bool play, int startMs = 0}) {
    _current = track;
    _next = null;
    _loading = true;
    _movingOn = false;
    _lastPosition = -1000;
    _command(['set', 'pause', play ? 'no' : 'yes']);
    _command([
      'loadfile',
      track.file,
      'replace',
      '-1',
      _options(track, startMs),
    ]);
    // mpv only reports changes, and it may be unpaused already.
    _playing = play;
    onEvent(PlayingChanged(play));
    _showNowPlaying();
  }

  String _options(Track t, int startMs) => [
    'start=${(t.fromMs + startMs) / 1000}',
    if (t.toMs > 0) 'end=${t.toMs / 1000}',
    'volume-gain=${t.gainDb.toStringAsFixed(2)}',
  ].join(',');

  @override
  void setNext(Track? track) {
    _next = track;
    _command(['playlist-clear']); // Leaves the song that is playing.
    if (track != null) {
      _command([
        'loadfile',
        track.file,
        'append-play',
        '-1',
        _options(track, 0),
      ]);
    }
  }

  @override
  void play() => _command(['set', 'pause', 'no']);
  @override
  void pause() => _command(['set', 'pause', 'yes']);

  @override
  void stop() {
    _current = _next = null;
    _movingOn = false;
    _command(['stop']); // Empties mpv's playlist too.
    _showNowPlaying();
  }

  @override
  void seek(int ms) {
    _lastPosition = -1000;
    final from = _current?.fromMs ?? 0;
    _command(['seek', '${(from + ms) / 1000}', 'absolute+exact']);
  }

  @override
  void setGain(double db) =>
      _command(['set', 'volume-gain', db.toStringAsFixed(2)]);

  /// The old file stays readable for as long as mpv has it open.
  @override
  bool retagged(Track track) {
    _current = track;
    _showNowPlaying();
    return true;
  }

  @override
  void setVolume(double volume) => _command(['set', 'volume', '$volume']);

  @override
  void dispose() {
    _mpv.setWakeup(_handle, nullptr, nullptr);
    _wakeup.close();
    _mpv.terminate(_handle);
  }
}
