import 'dart:async';
import 'dart:ffi';
import 'dart:math';

import 'audio_engine.dart';
import 'mpv.dart';

/// Measures loudness with the EBU R128 filter built into libmpv.
class MpvLoudnessMeter extends LoudnessMeter {
  final Mpv _mpv;
  late final Pointer<Void> _handle;
  late final NativeCallable<Void Function(Pointer<Void>)> _wakeup;
  Completer<LoudnessReading?>? _pending;
  bool _loaded = false;

  MpvLoudnessMeter(String library) : _mpv = Mpv(DynamicLibrary.open(library)) {
    _handle = _mpv.start({
      'ao': 'null',
      'ao-null-untimed': 'yes',
      'keep-open': 'yes', // So the result can still be read at the end.
      'ad-lavc-threads': '1',
      // The second filter drops the silence at the start; how many samples
      // that leaves tells how long the silence was.
      'af':
          '@r128:lavfi=[ebur128=metadata=1:peak=sample,'
          'silencedetect=noise=-50dB:duration=1,$_count],'
          '@rest:lavfi=[silenceremove=start_periods=1:start_threshold=-50dB:'
          'detection=peak,$_count]',
    });
    _mpv.watch(_handle, 'eof-reached', mpvFormatFlag);
    _wakeup = NativeCallable.listener((Pointer<Void> _) => _drain());
    _mpv.setWakeup(_handle, _wakeup.nativeFunction, nullptr);
  }

  static const _count =
      'astats=metadata=1:measure_perchannel=none:'
      'measure_overall=Number_of_samples';

  @override
  Future<LoudnessReading?> measure(String file) {
    assert(_pending == null, 'One file at a time');
    _loaded = false;
    final pending = _pending = Completer();
    _mpv.command(_handle, ['loadfile', file, 'replace']);
    _mpv.command(_handle, ['set', 'pause', 'no']);
    return pending.future;
  }

  void _drain() {
    while (true) {
      final e = _mpv.waitEvent(_handle, 0).ref;
      switch (e.id) {
        case mpvEventNone:
          return;
        case mpvEventFileLoaded:
          _loaded = true;
        case mpvEventEndFile:
          if (e.data.cast<MpvEndFile>().ref.reason == mpvEndError) {
            _finish(null);
          }
        case mpvEventProperty:
          final p = e.data.cast<MpvProperty>().ref;
          if (_loaded && p.data != nullptr && p.data.cast<Int32>().value != 0) {
            _finish(_read());
          }
      }
    }
  }

  LoudnessReading? _read() {
    double? number(String property) =>
        double.tryParse(_mpv.get(_handle, property) ?? '');
    double? value(String key) =>
        number('af-metadata/r128/by-key/lavfi.r128.$key');
    double? samples(String filter) => number(
      'af-metadata/$filter/by-key/lavfi.astats.Overall.Number_of_samples',
    );
    final lufs = value('I');
    if (lufs == null) return null;
    var peak = 0.0;
    for (var ch = 0; ch < 8; ch++) {
      peak = max(peak, value('sample_peaks_ch$ch') ?? 0);
    }
    final all = samples('r128') ?? 0, rest = samples('rest') ?? all;
    final rate = number('audio-params/samplerate') ?? 0;
    // Where the last long silence began, unless sound followed it.
    final quiet = number('af-metadata/r128/by-key/lavfi.silence_start') ?? 0;
    final sound = number('af-metadata/r128/by-key/lavfi.silence_end') ?? 0;
    return (
      lufs: lufs,
      peakDb: peak > 0 ? 20 * log(peak) / ln10 : 0,
      soundFromMs: rate > 0 ? ((all - rest) / rate * 1000).round() : 0,
      soundToMs: quiet > sound ? (quiet * 1000).round() : 0,
    );
  }

  void _finish(LoudnessReading? r) {
    _loaded = false;
    final p = _pending;
    _pending = null;
    p?.complete(r);
  }

  void dispose() {
    _mpv.setWakeup(_handle, nullptr, nullptr);
    _wakeup.close();
    _mpv.terminate(_handle);
  }
}
