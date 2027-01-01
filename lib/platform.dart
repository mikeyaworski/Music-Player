import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'core/files.dart';
import 'core/updater.dart';
import 'engine/audio_engine.dart';
import 'engine/mpv_engine.dart';
import 'engine/mpv_loudness.dart';
import 'engine/native_engine.dart';
import 'version.dart';

final _system = MethodChannel(
  'music_player/${Platform.isMacOS ? 'macos' : Platform.operatingSystem}',
);

/// Private per-device folder for the index and settings. Never synced.
Future<String> dataDir() async {
  final override = Platform.environment['MUSIC_PLAYER_DATA'];
  if (override != null && override.isNotEmpty) return override;
  if (Platform.isAndroid || Platform.isMacOS) {
    return (await _system.invokeMethod<String>('dataDir'))!;
  }
  if (Platform.isWindows) {
    return joinPath(Platform.environment['APPDATA']!, 'Music Player');
  }
  throw UnsupportedError('${Platform.operatingSystem} is not supported yet');
}

// Full path, so Windows can't pick up a DLL from somewhere else.
String get _libmpv =>
    '${File(Platform.resolvedExecutable).parent.path}\\libmpv-2.dll';

AudioEngine createEngine() {
  return Platform.isWindows ? MpvEngine(_libmpv) : NativeEngine();
}

LoudnessMeter createLoudnessMeter() =>
    Platform.isWindows ? MpvLoudnessMeter(_libmpv) : NativeLoudnessMeter();

/// Makes this app, and no other, receive the keyboard's media keys.
void claimMediaKeys(bool claim) {
  if (Platform.isWindows) {
    _system.invokeMethod<void>('claimKeys', claim).ignore();
  }
}

/// Shows the app's icon in an accent color: on Android's home screen, on the
/// Windows taskbar or in the Mac's Dock.
void showIcon(String color) =>
    _system.invokeMethod<void>('showIcon', color).ignore();

/// What the user knows this device by.
Future<String> deviceName() async {
  if (Platform.isAndroid) {
    return await _system.invokeMethod<String>('deviceName') ?? 'Phone';
  }
  return Platform.localHostname.replaceFirst(RegExp(r'\.local$'), '');
}

/// Android drops what is sent to all devices on the network, to save power,
/// unless an app asks for it.
void hearBroadcasts(bool on) {
  if (Platform.isAndroid) {
    _system.invokeMethod<void>('hearBroadcasts', on).ignore();
  }
}

/// Whether the system has a file manager to open folders in.
bool get canShowFolders => !Platform.isAndroid;

/// Touch first, so no dragging with a mouse.
bool isPhone = Platform.isAndroid; // Tests change this.

bool isDesktopWindows = Platform.isWindows; // Tests change this.

/// Whether yt-dlp and ffmpeg can run here, to search for and download songs.
/// On Android they do so in Termux, which the user is asked to set up first.
bool canImport =
    Platform.isWindows ||
    Platform.isMacOS ||
    Platform.isAndroid; // Tests change this.

/// Both return false if the file or folder is no longer there.
Future<bool> showInFolder(String file) async =>
    await _system.invokeMethod<bool>('showInFolder', _native(file)) ?? false;

Future<bool> openFolder(String folder) async =>
    await _system.invokeMethod<bool>('openFolder', _native(folder)) ?? false;

/// Null while the app is being developed.
Updater? createUpdater(String dataDir) {
  if (!kReleaseMode) return null;
  if (Platform.isWindows) {
    final app = File(Platform.resolvedExecutable).parent.path;
    if (removeLeftovers(app)) {
      // Explorer would go on showing the old version's icon for the program.
      _system.invokeMethod<void>('refreshIcons').ignore();
    }
    return Updater(
      version: appVersion,
      asset: 'music-player.zip',
      dataDir: dataDir,
      install: (zip) async {
        await installZip(zip, app);
        return true;
      },
    )..cleanUp();
  }
  return Updater(
    version: appVersion,
    asset: Platform.isAndroid ? 'music-player.apk' : 'music-player.dmg',
    dataDir: dataDir,
    install: _installNatively,
  )..cleanUp();
}

/// Android asks the user, and ends the app if they agree. macOS only puts the
/// newer version in place.
Future<bool> _installNatively(File file) async {
  try {
    return await _system.invokeMethod<bool>('install', file.path) ?? false;
  } on PlatformException catch (e) {
    throw UpdateException(e.message ?? 'The update couldn\'t be installed.');
  }
}

/// Starts the newer version that is now in place, and ends this one.
Future<bool> restart() async {
  final app = File(Platform.resolvedExecutable).parent.path;
  return await _system.invokeMethod<bool>(
        'restart',
        _native(joinPath(app, 'music_player.exe')),
      ) ??
      false;
}

/// Opens a web page in the browser.
Future<bool> openLink(Uri link) async {
  try {
    return await _system.invokeMethod<bool>('openLink', '$link') ?? false;
  } on PlatformException {
    return false;
  }
}

Uri youtubeVideo(String id) =>
    Uri.https('www.youtube.com', '/watch', {'v': id});

Uri youtubeSearch(String text) =>
    Uri.https('www.youtube.com', '/results', {'search_query': text});

String _native(String path) =>
    Platform.isWindows ? path.replaceAll('/', '\\') : path;

/// Android's "All files access", or macOS's memory of which folder was chosen.
Future<bool> hasStorageAccess() async =>
    Platform.isWindows ||
    (await _system.invokeMethod<bool>('hasStorageAccess'))!;

Future<void> requestStorageAccess() =>
    _system.invokeMethod<void>('requestStorageAccess');

/// The part of Android's internal storage that apps can share.
Future<String> sharedStorage() async =>
    (await _system.invokeMethod<String>('sharedStorage'))!;

/// Internal storage and any SD cards.
Future<List<String>> storageRoots() async =>
    (await _system.invokeListMethod<String>('storageRoots'))!;

/// Asks where to save a ZIP. False if the user cancelled.
Future<bool> saveZip(String name, Uint8List bytes) async {
  if (Platform.isAndroid) {
    return (await _system.invokeMethod<bool>('saveFile', {
      'name': name,
      'bytes': bytes,
    }))!;
  }
  final path = await _system.invokeMethod<String>('pickSaveFile', name);
  if (path == null) return false;
  await File(path).writeAsBytes(bytes, flush: true);
  return true;
}

/// Asks for a ZIP and returns its contents. Null if the user cancelled.
Future<Uint8List?> openZip() async {
  if (Platform.isAndroid) return _system.invokeMethod<Uint8List>('openFile');
  final path = await _system.invokeMethod<String>('pickFile');
  return path == null ? null : File(path).readAsBytes();
}

/// Asks for a CSV, or a ZIP of those. Null if the user cancelled.
Future<File?> pickSongList() async {
  final path = await _system.invokeMethod<String>('pickSongList');
  return path == null ? null : File(path);
}

Future<String?> pickFolderWithSystemDialog() async {
  final path = await _system.invokeMethod<String>('pickFolder');
  return Platform.isWindows ? path?.replaceAll('\\', '/') : path;
}
