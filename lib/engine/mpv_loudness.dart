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
      'af': '@r128:lavfi=[ebur128=metadata=1:peak=sample]',
    });
    _mpv.watch(_handle, 'eof-reached', mpvFormatFlag);
    _wakeup = NativeCallable.listener((Pointer<Void> _) => _drain());
    _mpv.setWakeup(_handle, _wakeup.nativeFunction, nullptr);
  }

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
    double? value(String key) => double.tryParse(
      _mpv.get(_handle, 'af-metadata/r128/by-key/lavfi.r128.$key') ?? '',
    );
    final lufs = value('I');
    if (lufs == null) return null;
    var peak = 0.0;
    for (var ch = 0; ch < 8; ch++) {
      peak = max(peak, value('sample_peaks_ch$ch') ?? 0);
    }
    return (lufs: lufs, peakDb: peak > 0 ? 20 * log(peak) / ln10 : 0);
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
