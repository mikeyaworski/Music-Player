import 'dart:convert';
import 'dart:math';

import 'synced_file.dart';

/// What the user's devices have in common, so that they let each other control
/// them. It is in the music folder, so devices that sync that have the same.
class RemoteSecret extends SyncedFile {
  RemoteSecret() : super('remote-secret');

  /// Shorter ones could be guessed.
  static const minLength = 16;

  String? _value;

  /// Null if there is none, or one that is too short.
  String? get value => _value;

  static bool isGood(String secret) => secret.trim().length >= minLength;

  @override
  void open(String root) {
    _value = null;
    super.open(root);
  }

  /// Makes one if there is none yet.
  void ensure() {
    if (_value != null || read().isNotEmpty) return;
    final random = Random.secure();
    set(base64Url.encode([for (var i = 0; i < 24; i++) random.nextInt(256)]));
  }

  void set(String secret) {
    write([secret.trim()]);
    reload();
  }

  @override
  void show(List<String> lines) {
    // While it is being synced the file may be gone for a moment.
    if (lines.isEmpty) return;
    _value = isGood(lines.first) ? lines.first : null;
  }

  /// Two devices that each made one have to end up with the same.
  @override
  bool merge(List<String> lines, List<String> other) {
    if (other.isEmpty) return false;
    if (lines.isNotEmpty && lines.first.compareTo(other.first) <= 0) {
      return false;
    }
    lines
      ..clear()
      ..add(other.first);
    return true;
  }
}
