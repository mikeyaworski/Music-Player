import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'secure_link.dart';
import 'synced_file.dart';

/// What the user's devices have in common, so that they let each other control
/// them. It is in the music folder, so devices that sync that have the same.
///
/// It is always made by the app: anyone on the network can record what devices
/// send and try secrets on that, and would find one that a person made up.
///
/// The file has the secret, and below it how many times it was replaced.
class RemoteSecret extends SyncedFile {
  RemoteSecret() : super('remote-secret');

  static const _bytes = 32;

  /// What the app makes: 32 bytes as Base64, or 24 up to version 1.19.0.
  static final _made = RegExp(r'^([\w-]{43}=|[\w-]{32})$');

  String? _value;

  /// Null if there is none, or one that the app didn't make.
  String? get value => _value;

  @override
  void open(String root) {
    _value = null;
    super.open(root);
  }

  /// Makes one if there is none yet, or only one that somebody made up.
  void ensure() {
    if (_value != null) return;
    final lines = read();
    if (lines.isEmpty || !_isGood(lines)) replace();
  }

  /// Makes another. Devices that don't get it can't control the others any more.
  void replace() {
    final lines = read();
    set(
      base64Url.encode(randomBytes(_bytes)),
      lines.isEmpty ? 0 : _replaced(lines) + 1,
    );
  }

  @visibleForTesting
  void set(String secret, [int replaced = 0]) {
    write([secret, '$replaced']);
    reload();
  }

  static bool _isGood(List<String> lines) => _made.hasMatch(lines.first);

  static int _replaced(List<String> lines) =>
      lines.length < 2 ? 0 : int.tryParse(lines[1]) ?? 0;

  @override
  void show(List<String> lines) {
    // While it is being synced the file may be gone for a moment.
    if (lines.isEmpty) return;
    _value = _isGood(lines) ? lines.first : null;
  }

  /// Devices that each made one have to end up with the same. One that was
  /// replaced must not come back, as others may know it.
  @override
  bool merge(List<String> lines, List<String> other) {
    if (other.isEmpty || !_isGood(other)) return false;
    if (lines.isNotEmpty && _isGood(lines)) {
      final newer = _replaced(other).compareTo(_replaced(lines));
      if (newer < 0) return false;
      if (newer == 0 && lines.first.compareTo(other.first) <= 0) return false;
    }
    lines
      ..clear()
      ..addAll(other);
    return true;
  }
}
