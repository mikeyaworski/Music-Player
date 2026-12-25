import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../engine/audio_engine.dart';
import 'files.dart';
import 'song.dart';

/// Volume normalization: remembers how loud each song is and works out the
/// change that makes them all sound equally loud. Audio files are never
/// modified. Songs are measured on this device, a little ahead of playback.
class Loudness {
  /// The level Spotify and YouTube aim for too.
  static const targetLufs = -14.0;

  /// Used until a song has been measured. Most music needs turning down.
  static const _guessDb = -5.0;

  final LoudnessMeter _meter;
  final File _file;
  bool enabled = true;

  /// What to measure, most urgent first.
  Iterable<Song> Function() wanted = () => const [];

  /// Measured when nothing is urgent. Empty to save a phone's battery.
  Iterable<Song> Function() spare = () => const [];
  String Function(Song) absolute = (s) => s.path;
  void Function(Song) onMeasured = (_) {};

  /// Per song: [size, modifiedMs, lufs, peakDb]; no levels if unreadable.
  final Map<String, List<num>> _known = {};
  bool _busy = false;
  DateTime _savedAt = DateTime.now();

  Loudness(this._meter, String dataDir)
    : _file = File(joinPath(dataDir, 'loudness.json')) {
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      j.forEach((k, v) => _known[k] = (v as List).cast<num>());
    } catch (_) {
      // Nothing measured yet, or a damaged file: measure again.
    }
  }

  /// Everything measured so far, for a backup.
  Map<String, dynamic> get measured => Map.of(_known);

  /// Takes over measurements from a backup. They only count for files with the
  /// same size and date, so wrong ones do no harm.
  void addMeasured(Map<String, dynamic> from) {
    from.forEach((path, v) {
      if (v is List &&
          (v.length == 2 || v.length == 4) &&
          !v.any((e) => e is! num)) {
        _known.putIfAbsent(path, () => v.cast<num>());
      }
    });
    _save();
  }

  List<num>? _entry(Song s) {
    final e = _known[s.path];
    return e != null && e[0] == s.size && e[1] == s.modifiedMs ? e : null;
  }

  double gainFor(Song s) {
    if (!enabled) return 0;
    final e = _entry(s);
    if (e == null) return _guessDb;
    if (e.length < 4) return 0;
    return gain(e[2].toDouble(), e[3].toDouble());
  }

  /// Quiet songs are raised only as far as their peaks allow, so they never
  /// distort.
  static double gain(double lufs, double peakDb) {
    if (lufs <= -60) return 0; // Silence.
    final wanted = targetLufs - lufs;
    return wanted <= 0 ? wanted : min(wanted, min(12, max(0, -peakDb)));
  }

  /// Starts measuring if there is anything left to measure.
  Future<void> poke() async {
    if (_busy) return;
    _busy = true;
    try {
      while (enabled) {
        final song = wanted()
            .followedBy(spare())
            .where((s) => _entry(s) == null)
            .firstOrNull;
        if (song == null) break;
        final r = await _meter.measure(absolute(song));
        _known[song.path] = [
          song.size,
          song.modifiedMs,
          if (r != null) ...[r.lufs, r.peakDb],
        ];
        onMeasured(song);
        if (DateTime.now().difference(_savedAt).inSeconds > 20) _save();
      }
    } finally {
      _busy = false;
      _save();
    }
  }

  void _save() {
    _savedAt = DateTime.now();
    try {
      writeAtomically(_file, jsonEncode(_known));
    } on FileSystemException {
      // They'll simply be measured again next time.
    }
  }
}
