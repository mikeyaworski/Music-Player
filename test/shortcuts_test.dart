import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/shortcuts.dart';

void main() {
  late Directory dir;
  late String root;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('shortcuts');
    root = dir.path.replaceAll('\\', '/');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('keys can be written down and read back', () {
    for (final (text, chord) in [
      ('Ctrl+Up', const Chord(LogicalKeyboardKey.arrowUp, ctrl: true)),
      ('F2', const Chord(LogicalKeyboardKey.f2)),
      ('/', const Chord(LogicalKeyboardKey.slash)),
      (
        'Alt+Shift+É',
        const Chord(LogicalKeyboardKey(0xe9), alt: true, shift: true),
      ),
      ('Ctrl++', const Chord(LogicalKeyboardKey.add, ctrl: true)),
      ('Ctrl+Page Up', const Chord(LogicalKeyboardKey.pageUp, ctrl: true)),
      ('Numpad 5', const Chord(LogicalKeyboardKey.numpad5)),
    ]) {
      expect(Chord.parse(text), chord, reason: text);
      expect(Chord.parse('$chord'), chord, reason: '$chord');
    }
    expect(Chord.parse('cmd + shift + l').toString(), 'Ctrl+Shift+L');
    expect(Chord.parse(''), null);
    expect(Chord.parse('Ctrl+nonsense'), null);
  });

  test('every shortcut starts with keys of its own', () {
    final all = [for (final a in ShortcutAction.values) a.standard];
    expect(all.toSet(), hasLength(all.length));
    expect(all.where((c) => c.reserved), isEmpty);
    for (final c in all) {
      expect(Chord.parse('$c'), c);
    }
  });

  test('keeps changes in a file that syncs', () {
    final keys = KeyShortcuts()..open(root);
    addTearDown(keys.dispose);
    final file = File('$root/Config/shortcuts.txt');
    expect('${keys[ShortcutAction.like]}', 'Ctrl+L');
    expect(file.existsSync(), false); // Until something is changed.

    // Takes the keys away from "Mute".
    final m = Chord.parse('Ctrl+M')!;
    expect(keys.set(ShortcutAction.like, m), ShortcutAction.mute);
    expect(keys.actionFor(m), ShortcutAction.like);
    expect(keys[ShortcutAction.mute], null);
    expect(file.readAsLinesSync(), ['like = Ctrl+M', 'mute =']);

    // Back to normal, which needn't be in the file.
    keys.set(ShortcutAction.like, ShortcutAction.like.standard);
    expect(file.readAsLinesSync(), ['mute =']);

    // Another device changed some too; what it doesn't know here stays.
    final other = File(
      '$root/Config/shortcuts.sync-conflict-20260101-120000-ABCDEFG.txt',
    )..writeAsStringSync('mute = F9\nedit = F4\nnewer = F5\nnext = rubbish\n');
    keys.reload();
    expect(other.existsSync(), false);
    expect(keys[ShortcutAction.mute], null);
    expect('${keys[ShortcutAction.edit]}', 'F4');
    expect('${keys[ShortcutAction.next]}', 'Ctrl+Right');
    keys.set(ShortcutAction.search, null);
    expect(file.readAsStringSync(), contains('newer = F5'));

    keys.resetAll();
    expect(keys.changes, isEmpty);
    expect(keys[ShortcutAction.mute], ShortcutAction.mute.standard);
  });

  test('moves songs step by step and saves once', () async {
    final file = File('$root/Playlists/A.m3u8')..createSync(recursive: true);
    void put(String names) => file.writeAsStringSync(
      names.split('').map((n) => '../$n.mp3\n').join(),
    );
    put('abcde');
    final store = PlaylistStore()..open(root);
    addTearDown(store.dispose);
    String shown() =>
        store.named('A')!.entries.map((e) => e.path.substring(0, 1)).join();
    String saved() => parseM3u(
      file.readAsStringSync(),
      root,
    ).map((e) => e.path.substring(0, 1)).join();
    void step(String names, {required bool up}) => store.step(
      store.named('A')!,
      {for (final n in names.split('')) shown().indexOf(n)},
      up: up,
    );

    step('ce', up: true);
    expect(shown(), 'acbed');
    step('ce', up: true);
    expect(shown(), 'caebd');
    step('ce', up: true); // The first one is there already.
    expect(shown(), 'ceabd');
    step('ce', up: true);
    expect(shown(), 'ceabd');
    expect(saved(), 'abcde');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(saved(), 'ceabd');

    step('ea', up: false);
    expect(shown(), 'cbead');
    // Something that arrives meanwhile isn't lost.
    put('ceabdx');
    store.reload();
    expect(shown(), 'cbeadx');
    expect(saved(), 'cbeadx');

    // Anything else is done after the move.
    step('x', up: true);
    store.removeAt(store.named('A')!, {shown().indexOf('x')});
    expect(saved(), 'cbead');
    step('d', up: true);
    store.rename(store.named('A')!, 'B');
    expect(store.playlists.single.name, 'B');
    expect(
      store.playlists.single.entries.map((e) => e.path).toList()[3],
      'd.mp3',
    );
  });
}
