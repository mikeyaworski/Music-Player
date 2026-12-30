import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'car.dart';
import 'core/shortcuts.dart';
import 'lock_screen.dart';
import 'platform.dart' as platform;
import 'ui/home.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';

Future<void> main() async {
  InstantBinding();
  final app = await AppModel.load();
  if (Platform.isAndroid) {
    CarBrowser(app).attach();
    LockScreen(app.controls, app.remote).attach();
  }
  runApp(MusicApp(app: app));
}

/// Tells Flutter that the user wants no animations, which makes menus, dialogs,
/// pages and hover effects appear within a frame or two.
class InstantBinding extends WidgetsFlutterBinding {
  @override
  bool get disableAnimations => true;
}

class MusicApp extends StatefulWidget {
  final AppModel app;
  const MusicApp({super.key, required this.app});

  @override
  State<MusicApp> createState() => _MusicAppState();
}

class _MusicAppState extends State<MusicApp> with WidgetsBindingObserver {
  AppModel get app => widget.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      app.remote.secret.reload();
      app.remote.setVisible(true);
      // Playlists may have been synced while the app was in the background.
      app.playlists.reload();
      app.later.reload();
      app.shortcuts.reload();
    } else if (state != AppLifecycleState.inactive) {
      app.player.save();
      app.playlists.flush();
      // Only a phone's screen has to do without it.
      if (platform.isPhone) app.remote.setVisible(false);
    }
  }

  @override
  Widget build(BuildContext context) => AppScope(
    app: app,
    child: ValueListenableBuilder(
      valueListenable: app.accent,
      builder: (_, accent, _) => MaterialApp(
        title: 'Music Player',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: app.messenger,
        theme: buildTheme(accent),
        home: ListenableBuilder(
          listenable: app.library,
          builder: (_, _) =>
              app.library.root == null ? const WelcomePage() : const Home(),
        ),
        builder: (_, child) =>
            Focus(canRequestFocus: false, onKeyEvent: _onKey, child: child!),
      ),
    ),
  );

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final chord = e is KeyUpEvent ? null : Chord.of(e);
    if (chord == null || app.library.root == null) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    final typing =
        focused?.findAncestorStateOfType<EditableTextState>() != null;
    var action = app.shortcuts.actionFor(chord);
    // Text fields need their keys, except for getting to the search, and from
    // there to the playlists for the selected songs.
    final leaves =
        action == ShortcutAction.search ||
        action == ShortcutAction.addToPlaylist;
    if (typing && (!leaves || !chord.ctrl && !chord.alt)) {
      action = null;
    }
    final repeat = e is KeyRepeatEvent;
    if (action != null && repeat && !action.repeats) {
      return KeyEventResult.handled;
    }
    final handled =
        action != null && app.control(action) ||
        app.screenKeys(chord, action, typing: typing, repeat: repeat);
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }
}
