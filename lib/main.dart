import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'ui/home.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';

Future<void> main() async {
  InstantBinding();
  runApp(MusicApp(app: await AppModel.load()));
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
      // Playlists may have been synced while the app was in the background.
      app.playlists.reload();
      app.later.reload();
    } else if (state != AppLifecycleState.inactive) {
      app.player.save();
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

  /// Space plays or pauses; Ctrl/Cmd + arrows skip. Not while typing.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (e is! KeyDownEvent ||
        app.library.root == null ||
        focused?.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final mod = keys.isControlPressed || keys.isMetaPressed;
    if (e.logicalKey == LogicalKeyboardKey.space && !mod) {
      app.player.toggle();
    } else if (e.logicalKey == LogicalKeyboardKey.arrowRight && mod) {
      app.player.next();
    } else if (e.logicalKey == LogicalKeyboardKey.arrowLeft && mod) {
      app.player.previous();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }
}
