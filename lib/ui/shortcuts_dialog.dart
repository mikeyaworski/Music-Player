import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../core/shortcuts.dart';
import 'theme.dart';

Future<void> showShortcuts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _ShortcutsDialog(),
);

class _ShortcutsDialog extends StatefulWidget {
  const _ShortcutsDialog();
  @override
  State<_ShortcutsDialog> createState() => _ShortcutsDialogState();
}

class _ShortcutsDialogState extends State<_ShortcutsDialog> {
  final _focus = FocusNode(debugLabel: 'shortcuts');

  /// The one that the next keys are for.
  ShortcutAction? _editing;
  String _message = '';

  KeyShortcuts get _shortcuts => AppScope.of(context).shortcuts;

  String _label(Chord c) => c.label(mac: Platform.isMacOS);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _edit(ShortcutAction? a) {
    setState(() {
      _editing = a;
      _message = '';
    });
    _focus.requestFocus();
  }

  void _set(ShortcutAction action, Chord? chord) {
    var message = '';
    AppScope.of(context).tryEdit(() {
      final loser = _shortcuts.set(action, chord);
      if (loser != null) {
        message =
            '${_label(chord!)} was "${loser.label}", which has no keys now.';
      }
    });
    setState(() {
      _editing = null;
      _message = message;
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final action = _editing;
    if (action == null) return KeyEventResult.ignored;
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    final chord = Chord.of(e);
    if (chord == null) return KeyEventResult.handled; // More is to come.
    if (chord.plain && chord.key == LogicalKeyboardKey.escape) {
      _edit(null);
    } else if (chord.reserved) {
      setState(
        () => _message = '${_label(chord)} always does the same. Try others.',
      );
    } else {
      _set(action, chord);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final titles = Theme.of(context).textTheme.titleSmall;
    Widget group(String title, bool songs) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 4),
          child: Text(title, style: titles),
        ),
        for (final a in ShortcutAction.values)
          if (a.songs == songs) _row(a),
      ],
    );
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: _shortcuts,
        builder: (context, _) => AlertDialog(
          title: const Text('Keyboard shortcuts'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Click one to change it. They sync with your music folder.',
                  style: TextStyle(color: Grays.faint),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(right: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        group('Player', false),
                        group('Selected songs', true),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Always there, so that the list doesn't jump.
                Text(
                  _editing == null ? _message : _hint,
                  style: const TextStyle(color: Grays.faint),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _shortcuts.changes.isEmpty
                  ? null
                  : () {
                      AppScope.of(context).tryEdit(_shortcuts.resetAll);
                      _edit(null);
                    },
              child: const Text('Reset all'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }

  String get _hint => _message.isEmpty
      ? 'Press the new keys, or Esc to keep the old ones.'
      : _message;

  Widget _row(ShortcutAction a) {
    final chord = _shortcuts[a], editing = a == _editing;
    final accent = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Expanded(child: Text(a.label)),
        TextButton(
          onPressed: () => _edit(editing ? null : a),
          child: Text(
            editing
                ? 'Press keys…'
                : chord == null
                ? 'None'
                : _label(chord),
            style: TextStyle(
              color: editing
                  ? accent
                  : chord == null
                  ? Grays.faint
                  : Grays.text,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Visibility(
          visible: chord != null,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: IconButton(
            tooltip: 'Turn off',
            iconSize: 18,
            onPressed: () => _set(a, null),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    );
  }
}
