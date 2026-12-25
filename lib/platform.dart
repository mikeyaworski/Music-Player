import 'dart:io';

import 'package:flutter/services.dart';

import 'core/files.dart';
import 'engine/android_engine.dart';
import 'engine/audio_engine.dart';
import 'engine/mpv_engine.dart';
import 'engine/mpv_loudness.dart';

const _windows = MethodChannel('music_player/windows');
const _android = MethodChannel('music_player/android');

/// Private per-device folder for the index and settings. Never synced.
Future<String> dataDir() async {
  final override = Platform.environment['MUSIC_PLAYER_DATA'];
  if (override != null && override.isNotEmpty) return override;
  if (Platform.isAndroid) {
    return (await _android.invokeMethod<String>('dataDir'))!;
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
  if (Platform.isAndroid) return AndroidEngine();
  if (Platform.isWindows) return MpvEngine(_libmpv);
  throw UnsupportedError('${Platform.operatingSystem} is not supported yet');
}

LoudnessMeter createLoudnessMeter() =>
    Platform.isAndroid ? AndroidLoudnessMeter() : MpvLoudnessMeter(_libmpv);

/// Makes this app, and no other, receive the keyboard's media keys.
void claimMediaKeys(bool claim) {
  if (Platform.isWindows) {
    _windows.invokeMethod<void>('claimKeys', claim).ignore();
  }
}

/// Whether the system has a file manager to open folders in.
bool get canShowFolders => Platform.isWindows;

/// Touch first, so no dragging with a mouse.
bool isPhone = Platform.isAndroid; // Tests change this.

bool get isDesktopWindows => Platform.isWindows;

/// Both return false if the file or folder is no longer there.
Future<bool> showInFolder(String file) async =>
    await _windows.invokeMethod<bool>(
      'showInFolder',
      file.replaceAll('/', '\\'),
    ) ??
    false;

Future<bool> openFolder(String folder) async =>
    await _windows.invokeMethod<bool>(
      'openFolder',
      folder.replaceAll('/', '\\'),
    ) ??
    false;

/// Android's "All files access"; other systems don't need to ask.
Future<bool> hasStorageAccess() async =>
    !Platform.isAndroid ||
    (await _android.invokeMethod<bool>('hasStorageAccess'))!;

Future<void> requestStorageAccess() =>
    _android.invokeMethod<void>('requestStorageAccess');

/// Internal storage and any SD cards.
Future<List<String>> storageRoots() async =>
    (await _android.invokeListMethod<String>('storageRoots'))!;

Future<String?> pickFolderWithSystemDialog() async =>
    (await _windows.invokeMethod<String>('pickFolder'))?.replaceAll('\\', '/');
