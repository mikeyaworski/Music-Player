@TestOn('windows')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music_player/app_model.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/main.dart';
import 'package:music_player/player.dart';
import 'package:music_player/ui/theme.dart';

class FakeEngine extends AudioEngine {
  @override
  void open(Track track, {required bool play, int startMs = 0}) =>
      onEvent(PlayingChanged(play));
  @override
  void setNext(Track? track) {}
  @override
  void play() => onEvent(PlayingChanged(true));
  @override
  void pause() => onEvent(PlayingChanged(false));
  @override
  void seek(int ms) {}
  @override
  void setGain(double db) {}
}

class FakeMeter extends LoudnessMeter {
  @override
  Future<LoudnessReading?> measure(String file) async => null;
}

/// Set to a folder to save pictures of the screens there.
final _shots = Platform.environment['SCREENSHOTS'];

void main() {
  late Directory dir;
  late AppModel app;

  setUpAll(() async {
    if (_shots == null) return;
    Future<ByteData> read(String f) async =>
        ByteData.sublistView(File(f).readAsBytesSync());
    final segoe = FontLoader('Segoe UI');
    for (final f in ['segoeui', 'seguisb', 'segoeuib']) {
      segoe.addFont(read('C:/Windows/Fonts/$f.ttf'));
    }
    await segoe.load();
    final icons = File(Platform.resolvedExecutable).parent.parent.parent.path;
    final font = Directory(icons)
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((f) => f.path.toLowerCase().endsWith('icons-regular.otf'));
    await (FontLoader('MaterialIcons')..addFont(read(font.path))).load();
  });

  Future<void> start(
    WidgetTester t, {
    Size size = const Size(1100, 720),
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    dir = Directory.systemTemp.createTempSync('ui');
    for (final (file, name) in [
      ('v24.mp3', 'One.mp3'), ('untagged_cbr.mp3', 'Two.mp3'), //
      ('untagged_cbr.mp3', 'Three.mp3'), ('untagged_cbr.mp3', 'Four.mp3'),
    ]) {
      File('test/fixtures/$file').copySync('${dir.path}/$name');
    }
    final root = dir.path.replaceAll('\\', '/');
    final library = Library('$root/.data')..open(root);
    await t.runAsync(library.refresh);
    final songs = {for (final s in library.songs) s.path: s};
    final store = PlaylistStore()..open(root);
    store.create('Morning', [
      songs['Two.mp3']!, songs['Three.mp3']!, songs['Four.mp3']!, //
    ]);
    store.create('Road trip', [songs['One.mp3']!]);
    final loudness = Loudness(FakeMeter(), '$root/.data');
    app = AppModel(
      library,
      store,
      PlayerController(FakeEngine(), library, '$root/.data'),
      loudness,
      '$root/.data',
    );
    await t.pumpWidget(RepaintBoundary(child: MusicApp(app: app)));
    await t.pumpAndSettle();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    app.player.save();
    app.playlists.dispose();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    dir.deleteSync(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (_shots == null) return;
    await t.runAsync(() async {
      final b = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final png = await (await b.toImage()).toByteData(
        format: ui.ImageByteFormat.png,
      );
      File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  List<String> entries(String name) => [
    for (final e in app.playlists.named(name)!.entries) e.path,
  ];

  Future<TestGesture> dragFrom(WidgetTester t, Finder what, Offset to) async {
    final g = await t.startGesture(
      t.getCenter(what),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(to);
    await t.pump();
    return g;
  }

  testWidgets('plays a song and shows it', (t) async {
    await start(t);
    await t.tap(find.text('Two'));
    await t.pumpAndSettle();
    expect(app.player.current!.path, 'Two.mp3');
    expect(find.text('Two'), findsNWidgets(2)); // The list and the player.
    app.player.position.value = 700;
    app.player.setShuffle(true);
    await t.pumpAndSettle();
    await shot(t, 'songs');
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(app.player.playing, isFalse);
    await finish(t);
  });

  testWidgets('searching filters and typing a space does not pause', (t) async {
    await start(t);
    await t.tap(find.text('Two'));
    await t.enterText(find.byType(TextField), 'cafe bjork');
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(app.player.playing, isTrue);
    expect(find.text('Café del Mar'), findsOneWidget);
    expect(find.text('Three'), findsNothing);
    await finish(t);
  });

  testWidgets('renames a playlist in place', (t) async {
    await start(t);
    await t.tap(find.text('Morning'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await shot(t, 'playlist_menu');
    await t.tap(find.text('Rename'));
    await t.pumpAndSettle();
    final field = find.ancestor(
      of: find.text('Morning'),
      matching: find.byType(TextField),
    );
    await t.enterText(field, 'Road trip');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(
      find.text('You already have a playlist with that name'),
      findsOneWidget,
    );
    await shot(t, 'rename');
    await t.enterText(find.byType(TextField).first, 'Evening');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(app.playlists.playlists.map((p) => p.name), [
      'Evening',
      'Road trip',
    ]);
    expect(find.text('Evening'), findsOneWidget);

    await t.tap(find.text('Evening'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Rename'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'Nope');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(app.playlists.named('Evening'), isNotNull);
    expect(find.byType(TextField), findsOneWidget); // Only the search box.
    await finish(t);
  });

  testWidgets('renaming takes the keyboard from the search box', (t) async {
    await start(t);
    await t.tap(find.byType(TextField)); // Search.
    await t.pumpAndSettle();
    await t.tap(find.text('Morning'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Rename'));
    await t.pumpAndSettle();
    final field = find.ancestor(
      of: find.text('Morning'),
      matching: find.byType(TextField),
    );
    expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await finish(t);
  });

  testWidgets('dragging a song onto a playlist adds it', (t) async {
    await start(t);
    final g = await dragFrom(
      t,
      find.text('Three'),
      t.getCenter(find.text('Road trip')), //
    );
    await t.pumpAndSettle();
    await shot(t, 'drag_to_playlist');
    await g.up();
    await t.pumpAndSettle();
    expect(entries('Road trip'), ['One.mp3', 'Three.mp3']);
    expect(app.player.hasSong, isFalse); // Dragging isn't clicking.
    await finish(t);
  });

  testWidgets('dragging within a playlist reorders it', (t) async {
    await start(t);
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    final below = t.getCenter(find.text('Four')) + const Offset(0, 10);
    final g = await dragFrom(t, find.text('Two'), below);
    await t.pumpAndSettle();
    await shot(t, 'reorder');
    await g.up();
    await t.pumpAndSettle();
    expect(entries('Morning'), ['Three.mp3', 'Four.mp3', 'Two.mp3']);
    await finish(t);
  });

  testWidgets('settings, song menu and accents', (t) async {
    await start(t);
    await t.tap(find.text('Two'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Show in folder'), findsOneWidget);
    await shot(t, 'song_menu');
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Library and settings'));
    await t.pumpAndSettle();
    expect(find.text('Open music folder'), findsOneWidget);
    await t.tap(find.text('Settings…'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Green'));
    await t.pumpAndSettle();
    expect(app.accent.value, Accent.green);
    await shot(t, 'settings');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Import a YouTube playlist'));
    await t.pumpAndSettle();
    await shot(t, 'import');
    await finish(t);
  });

  testWidgets('fits a phone', (t) async {
    await start(t, size: const Size(390, 800));
    await t.tap(find.text('Two'));
    await t.pumpAndSettle();
    await shot(t, 'phone_songs');
    await t.tap(find.text('Two').last);
    await t.pumpAndSettle();
    await shot(t, 'phone_player');
    await t.tapAt(const Offset(200, 40));
    await t.pumpAndSettle();
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    await shot(t, 'phone_playlist');
    await t.tap(find.text('Queue'));
    await t.pumpAndSettle();
    await shot(t, 'phone_queue');
    await finish(t);
  });
}
