import 'package:flutter/services.dart';

import 'synced_file.dart';

/// A key with the modifiers held down. Ctrl also stands for Cmd, so that the
/// same shortcuts fit a Mac.
class Chord {
  final bool ctrl, alt, shift;
  final LogicalKeyboardKey key;
  const Chord(
    this.key, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
  });

  /// Null if only a modifier was pressed.
  static Chord? of(KeyEvent e) {
    final keys = HardwareKeyboard.instance, key = e.logicalKey;
    if (_modifiers.contains(key)) return null;
    return Chord(
      key,
      ctrl: keys.isControlPressed || keys.isMetaPressed,
      alt: keys.isAltPressed,
      shift: keys.isShiftPressed,
    );
  }

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, //
    LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.altGraph, LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.numLock, LogicalKeyboardKey.fn,
  };

  static final _names = {
    LogicalKeyboardKey.arrowUp: 'Up',
    LogicalKeyboardKey.arrowDown: 'Down',
    LogicalKeyboardKey.arrowLeft: 'Left',
    LogicalKeyboardKey.arrowRight: 'Right',
    LogicalKeyboardKey.space: 'Space',
  };

  // Lower-case names of all keys, for reading them back.
  static final Map<String, LogicalKeyboardKey> _byName = {
    for (final k in LogicalKeyboardKey.knownLogicalKeys.toList().reversed)
      if (k.keyLabel.trim().isNotEmpty) k.keyLabel.toLowerCase(): k,
    for (final e in _names.entries) e.value.toLowerCase(): e.key,
  };

  /// Understands what [toString] gives, such as "Ctrl+Shift+Up".
  static Chord? parse(String text) {
    var rest = text.trim();
    var ctrl = false, alt = false, shift = false;
    while (true) {
      final m = RegExp(
        r'^(ctrl|cmd|alt|shift)\s*\+\s*(?=.)',
        caseSensitive: false,
      ).firstMatch(rest);
      if (m == null) break;
      switch (m[1]!.toLowerCase()) {
        case 'alt':
          alt = true;
        case 'shift':
          shift = true;
        default:
          ctrl = true;
      }
      rest = rest.substring(m.end);
    }
    final name = rest.toLowerCase();
    // Keys for letters such as é aren't among the known ones.
    final key =
        _byName[name] ??
        (name.runes.length == 1 ? LogicalKeyboardKey(name.runes.single) : null);
    return key == null ? null : Chord(key, ctrl: ctrl, alt: alt, shift: shift);
  }

  bool get plain => !ctrl && !alt && !shift;

  /// Keys that always do the same in the lists, or are needed to get around.
  bool get reserved =>
      key == LogicalKeyboardKey.escape ||
      key == LogicalKeyboardKey.tab ||
      ctrl && !alt && !shift && key == LogicalKeyboardKey.keyA ||
      plain && key == LogicalKeyboardKey.enter ||
      !ctrl && !alt && navigation.contains(key);

  static final navigation = {
    LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, //
    LogicalKeyboardKey.pageUp, LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.home, LogicalKeyboardKey.end,
  };

  String label({bool mac = false}) => [
    if (ctrl) mac ? 'Cmd' : 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    _names[key] ??
        (key.keyLabel.trim().isEmpty
            ? '#${key.keyId.toRadixString(16)}'
            : key.keyLabel),
  ].join('+');

  @override
  String toString() => label();

  @override
  bool operator ==(Object other) =>
      other is Chord &&
      other.key == key &&
      other.ctrl == ctrl &&
      other.alt == alt &&
      other.shift == shift;

  @override
  int get hashCode => Object.hash(key, ctrl, alt, shift);
}

/// What shortcuts can be set for. The names are in the file, so keep them.
enum ShortcutAction {
  playPause('Play or pause', 'Space'),
  next('Next song', 'Ctrl+Right'),
  previous('Previous song', 'Ctrl+Left'),
  forward('Forward 5 seconds', 'Shift+Right', repeats: true),
  back('Back 5 seconds', 'Shift+Left', repeats: true),
  volumeUp('Volume up', 'Ctrl+Shift+Up', repeats: true),
  volumeDown('Volume down', 'Ctrl+Shift+Down', repeats: true),
  mute('Mute', 'Ctrl+M'),
  shuffle('Shuffle', 'Ctrl+S'),
  repeat('Repeat', 'Ctrl+R'),
  search('Search', 'Ctrl+F'),
  moveUp('Move up in the playlist', 'Ctrl+Up', songs: true, repeats: true),
  moveDown(
    'Move down in the playlist',
    'Ctrl+Down',
    songs: true,
    repeats: true,
  ),
  moveToTop('Move to the top', 'Ctrl+Home', songs: true),
  moveToBottom('Move to the bottom', 'Ctrl+End', songs: true),
  remove('Remove from the playlist', 'Delete', songs: true),
  playNext('Play next', 'Ctrl+Enter', songs: true),
  addToQueue('Add to queue', 'Shift+Enter', songs: true),
  addToPlaylist('Add to playlist…', 'Ctrl+P', songs: true),
  like('Like', 'Ctrl+L', songs: true),
  edit('Edit details…', 'F2', songs: true),
  showInFolder('Show in folder', 'Ctrl+O', songs: true);

  final String label;
  final String _standard;

  /// Acts on the selected songs.
  final bool songs;

  /// Goes on while the keys are held down.
  final bool repeats;
  const ShortcutAction(
    this.label,
    this._standard, {
    this.songs = false,
    this.repeats = false,
  });

  Chord get standard => Chord.parse(_standard)!;
}

/// The keyboard shortcuts. The file has only those that the user changed, one
/// per line, as in "moveUp = Ctrl+Up". Nothing after the "=" turns one off.
class KeyShortcuts extends SyncedFile {
  KeyShortcuts() : super('shortcuts') {
    show(const []);
  }

  late Map<ShortcutAction, Chord?> _chords;
  late Map<Chord, ShortcutAction> _actions;

  /// The changed ones by name, also those that only a newer version knows.
  Map<String, String> changes = const {};

  Chord? operator [](ShortcutAction a) => _chords[a];
  ShortcutAction? actionFor(Chord c) => _actions[c];

  static (String, String)? _parse(String line) {
    final at = line.indexOf('=');
    if (at < 1 || line.startsWith('#')) return null;
    return (line.substring(0, at).trim(), line.substring(at + 1).trim());
  }

  @override
  void show(List<String> lines) {
    changes = {
      for (final l in lines)
        if (_parse(l) case (final name, final keys)) name: keys,
    };
    _chords = {
      for (final a in ShortcutAction.values)
        a: switch (changes[a.name]) {
          null => a.standard,
          '' => null,
          // Something that can't be read counts as not changed.
          final keys => Chord.parse(keys) ?? a.standard,
        },
    };
    _actions = {};
    // If two have the same keys, one that the user chose goes first.
    for (final mine in [true, false]) {
      _chords.forEach((action, chord) {
        if (chord != null && changes.containsKey(action.name) == mine) {
          _actions.putIfAbsent(chord, () => action);
        }
      });
    }
  }

  @override
  bool merge(List<String> lines, List<String> other) {
    final have = {for (final l in lines) _parse(l)?.$1};
    final more = other.where((l) => !have.contains(_parse(l)?.$1)).toList();
    lines.addAll(more);
    return more.isNotEmpty;
  }

  /// Null turns the shortcut off. Whatever had the same keys loses them, and
  /// is returned.
  ShortcutAction? set(ShortcutAction action, Chord? chord) {
    final loser = chord == null ? null : actionFor(chord);
    _update({
      action.name: '${chord ?? ''}',
      if (loser != null && loser != action) loser.name: '',
    });
    return loser == action ? null : loser;
  }

  void resetAll() {
    if (changes.isEmpty) return;
    write([]);
    reload();
  }

  /// Takes over the changes of a backup.
  void restore(Map<String, String> changes) {
    if (changes.isNotEmpty) _update(changes);
  }

  void _update(Map<String, String> updates) {
    final lines = read()
      ..removeWhere((l) => updates.containsKey(_parse(l)?.$1));
    final standard = {
      for (final a in ShortcutAction.values) a.name: '${a.standard}',
    };
    updates.forEach((name, keys) {
      if (standard[name] != keys) lines.add('$name = $keys'.trim());
    });
    write(lines);
    reload();
  }
}
