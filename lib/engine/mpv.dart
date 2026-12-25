import 'dart:ffi';

import 'package:ffi/ffi.dart';

// The parts of libmpv's client.h used here.
final class MpvEvent extends Struct {
  @Int32()
  external int id;
  @Int32()
  external int error;
  @Uint64()
  external int userdata;
  external Pointer<Void> data;
}

final class MpvEndFile extends Struct {
  @Int32()
  external int reason;
  @Int32()
  external int error;
}

final class MpvProperty extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int format;
  external Pointer<Void> data;
}

const mpvEventNone = 0, mpvEventStartFile = 6, mpvEventEndFile = 7;
const mpvEventFileLoaded = 8, mpvEventProperty = 22;
const mpvFormatFlag = 3, mpvFormatDouble = 5;
const mpvEndEof = 0, mpvEndError = 4;

class Mpv {
  final DynamicLibrary lib;
  Mpv(this.lib);
  late final create = lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'mpv_create',
      );
  late final initialize = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('mpv_initialize');
  late final terminate = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('mpv_terminate_destroy');
  late final setOption = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      >('mpv_set_option_string');
  late final commandAsync = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint64, Pointer<Pointer<Utf8>>),
        int Function(Pointer<Void>, int, Pointer<Pointer<Utf8>>)
      >('mpv_command_async');
  late final getString = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>)
      >('mpv_get_property_string');
  late final free = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('mpv_free');
  late final observe = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint64, Pointer<Utf8>, Int32),
        int Function(Pointer<Void>, int, Pointer<Utf8>, int)
      >('mpv_observe_property');
  late final waitEvent = lib
      .lookupFunction<
        Pointer<MpvEvent> Function(Pointer<Void>, Double),
        Pointer<MpvEvent> Function(Pointer<Void>, double)
      >('mpv_wait_event');
  late final setWakeup = lib
      .lookupFunction<
        Void Function(
          Pointer<Void>,
          Pointer<NativeFunction<Void Function(Pointer<Void>)>>,
          Pointer<Void>,
        ),
        void Function(
          Pointer<Void>,
          Pointer<NativeFunction<Void Function(Pointer<Void>)>>,
          Pointer<Void>,
        )
      >('mpv_set_wakeup_callback');

  Pointer<Void> start(Map<String, String> options) {
    final handle = create();
    if (handle == nullptr) throw StateError('libmpv could not start');
    using((a) {
      ({..._offlineAudioOnly, ...options}).forEach(
        (k, v) => setOption(
          handle,
          k.toNativeUtf8(allocator: a),
          v.toNativeUtf8(allocator: a),
        ),
      );
    });
    final error = initialize(handle);
    if (error < 0) throw StateError('libmpv could not start ($error)');
    return handle;
  }

  void command(Pointer<Void> handle, List<String> args) => using((a) {
    final argv = a<Pointer<Utf8>>(args.length + 1);
    for (var i = 0; i < args.length; i++) {
      argv[i] = args[i].toNativeUtf8(allocator: a);
    }
    argv[args.length] = nullptr;
    commandAsync(handle, 0, argv);
  });

  String? get(Pointer<Void> handle, String property) => using((a) {
    final s = getString(handle, property.toNativeUtf8(allocator: a));
    if (s == nullptr) return null;
    final value = s.toDartString();
    free(s.cast());
    return value;
  });

  void watch(Pointer<Void> handle, String property, int format) => using(
    (a) => observe(handle, 0, property.toNativeUtf8(allocator: a), format),
  );
}

const _offlineAudioOnly = {
  // Audio only: no window, no artwork.
  'vid': 'no', 'sid': 'no', 'audio-display': 'no', 'force-window': 'no',
  'idle': 'yes',
  // Local files only: no user config, scripts, helpers or network.
  'config': 'no', 'load-scripts': 'no', 'ytdl': 'no', 'terminal': 'no',
  'media-controls': 'no', // The app has its own.
  'input-default-bindings': 'no', 'input-media-keys': 'no',
  'access-references': 'no', 'autoload-files': 'no',
  'load-unsafe-playlists': 'no',
  'demuxer-lavf-o': 'protocol_whitelist=[file]',
};
