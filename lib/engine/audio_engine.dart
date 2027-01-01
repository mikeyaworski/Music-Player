/// What an engine needs to know about a song. [id] is the library path.
class Track {
  final String id, file, title, artist, album;

  /// Volume change that brings the song to the common loudness.
  final double gainDb;

  /// The part of the file to play, in ms; [toMs] is 0 for up to its end. To
  /// everyone else the song starts at 0 and is as long as this part.
  final int fromMs, toMs;
  const Track(
    this.id,
    this.file,
    this.title,
    this.artist,
    this.album,
    this.gainDb, {
    this.fromMs = 0,
    this.toMs = 0,
  });
}

sealed class EngineEvent {}

/// The song ended and the engine moved on to the preloaded one by itself.
class Advanced extends EngineEvent {
  final String id;
  Advanced(this.id);
}

/// The song ended and nothing was preloaded.
class Completed extends EngineEvent {}

/// A song couldn't be played. [Advanced] or [Completed] always follows.
class PlaybackFailed extends EngineEvent {}

class PlayingChanged extends EngineEvent {
  final bool playing;
  PlayingChanged(this.playing);
}

class PositionChanged extends EngineEvent {
  final int ms;
  PositionChanged(this.ms);
}

class DurationChanged extends EngineEvent {
  final int ms;
  DurationChanged(this.ms);
}

/// Next or previous was pressed on a headset, keyboard or lock screen.
class SkipPressed extends EngineEvent {
  final bool forward;
  SkipPressed(this.forward);
}

/// The play/pause key, which has to work even when nothing is loaded.
class TogglePressed extends EngineEvent {}

/// Plays one song and preloads the next, so the change-over is gapless.
abstract class AudioEngine {
  void Function(EngineEvent) onEvent = (_) {};
  void open(Track track, {required bool play, int startMs = 0});
  void setNext(Track? track);
  void play();
  void pause();

  /// Unloads the songs, so that the system no longer shows any either.
  void stop();
  void seek(int ms);

  /// Changes the [Track.gainDb] of the song that is playing.
  void setGain(double db);

  /// The current song's file was replaced by one with the same audio and other
  /// tags. False if the song has to be opened again to go on with it.
  bool retagged(Track track) => false;

  /// Shows the song of another device, which is controlled from here, where the
  /// system shows what plays: the lock screen, Control Center or the media
  /// overlay. Null for the engine's own song again. It has the title, artist,
  /// album, id, playing, positionMs, durationMs and volume.
  void showElsewhere(Map<String, Object?>? song) {}

  /// Shows only the app's name and the buttons there, not which song it is. For
  /// [showElsewhere], the caller leaves that out.
  void hideSong(bool hide) {}

  /// Called with what is pressed there meanwhile: play, pause, toggle, next,
  /// previous, seek with the position, or volume with that.
  void Function(String what, Object? value) onElsewhere = (_, _) {};

  /// 0 to 100.
  void setVolume(double volume) {}
  void dispose() {}
}

/// How loud a file is: perceived loudness in LUFS (EBU R128, as streaming
/// services use) and the highest sample, in dB below full scale. Also where the
/// first sound is, and where the last one ends if at least a second of silence
/// follows it, else 0. Silence is what stays below -50 dB.
typedef LoudnessReading = ({
  double lufs,
  double peakDb,
  int soundFromMs,
  int soundToMs,
});

/// Decodes files faster than real time to measure them.
abstract class LoudnessMeter {
  /// Null if the file can't be decoded.
  Future<LoudnessReading?> measure(String file);
}
