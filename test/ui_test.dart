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
import 'package:music_player/controls.dart';
import 'package:music_player/core/library.dart';
import 'package:music_player/core/loudness.dart';
import 'package:music_player/core/nearby.dart';
import 'package:music_player/core/playlists.dart';
import 'package:music_player/core/remote_secret.dart';
import 'package:music_player/core/song.dart';
import 'package:music_player/core/updater.dart';
import 'package:music_player/engine/audio_engine.dart';
import 'package:music_player/main.dart';
import 'package:music_player/platform.dart' as platform;
import 'package:music_player/player.dart';
import 'package:music_player/remote.dart';
import 'package:music_player/ui/player_bar.dart';
import 'package:music_player/ui/song_list.dart';
import 'package:music_player/ui/theme.dart';

import 'fake_youtube.dart';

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
  void stop() => onEvent(PlayingChanged(false));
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
    app.later.open(root);
    await t.pumpWidget(RepaintBoundary(child: MusicApp(app: app)));
    await t.pumpAndSettle();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    app.player.save();
    app.playlists.dispose();
    app.later.dispose();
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

  Future<void> play(WidgetTester t, String title) async {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text(title).first));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Play $title'));
    await t.pumpAndSettle();
    await mouse.removePointer();
  }

  /// Titles of the rows that a right-click would act on.
  Set<String> selected(WidgetTester t) => {
    for (final m in t.widgetList<Material>(find.byType(Material)))
      if (m.color == Grays.selected)
        for (final name in ['Café del Mar', 'Two', 'Three', 'Four'])
          if (find
              .descendant(of: find.byWidget(m), matching: find.text(name))
              .evaluate()
              .isNotEmpty)
            name,
  };

  /// Checks that [what] doesn't touch the sides of the row it is in, which can
  /// be seen while the mouse is over it.
  void expectRoom(WidgetTester t, Finder what, Type row) {
    final inside = t.getRect(what);
    final around = t.getRect(
      find.ancestor(of: what, matching: find.byType(row)).first,
    );
    expect(inside.left - around.left, greaterThanOrEqualTo(4));
    expect(around.right - inside.right, greaterThanOrEqualTo(4));
  }

  testWidgets('plays a song and shows it', (t) async {
    await start(t);
    await play(t, 'Two');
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

  testWidgets('controls another device', (t) async {
    await start(t);
    // Another device, with other songs, that tells this one that it is there.
    final there = Directory.systemTemp.createTempSync('there');
    final root = there.path.replaceAll('\\', '/');
    for (final name in ['Two', 'Three', 'Far away']) {
      File('test/fixtures/untagged_cbr.mp3').copySync('$root/$name.mp3');
    }
    final library = Library('$root/.data')..open(root);
    await t.runAsync(library.refresh);
    final player = PlayerController(FakeEngine(), library, '$root/.data');
    final volume = ValueNotifier<double>(60);
    final remote =
        Remote(
            Controls(player, library),
            secret: RemoteSecret()..open(root),
            volume: volume,
            setVolume: (v) => volume.value = v,
            toggleMute: () => volume.value = 0,
            listenPort: 47322,
            sendTo: [(InternetAddress.loopbackIPv4, Nearby.port)],
          )
          ..id = 'there'
          ..name = 'Living room';
    Future<void> until(bool Function() done) async {
      for (var i = 0; !done(); i++) {
        if (i == 500) fail('It took too long');
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      await t.pumpAndSettle();
    }

    app.remote.secret.open(dir.path.replaceAll('\\', '/'));
    expect(find.byTooltip('Devices'), findsNothing);
    await t.tap(find.byTooltip('Library and settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings…'));
    await t.pumpAndSettle();
    final toggle = find.text('Control other devices');
    await t.ensureVisible(toggle);
    await t.runAsync(() async {
      await t.tap(toggle);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pumpAndSettle();
    expect(app.remote.on, isTrue);
    final another = find.byTooltip('Make a new secret');
    await t.ensureVisible(another);
    await t.pumpAndSettle();
    await shot(t, 'remote_settings');
    final before = app.remote.secret.value;
    await t.tap(another);
    await t.pumpAndSettle();
    await shot(t, 'remote_new_secret');
    await t.runAsync(() async {
      await t.tap(find.text('Make a new one'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pumpAndSettle();
    expect(app.remote.secret.value, isNot(before));
    // What it says about that would be over the player.
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();

    await t.runAsync(() async {
      player.playFrom([
        library.find('Far away.mp3')!,
        library.find('Two.mp3')!,
      ], 0);
      remote.secret.set(app.remote.secret.value!);
      remote.setOn(true);
    });
    await until(() => app.remote.devices.isNotEmpty);
    // There is a button for it, though nothing plays here.
    await shot(t, 'remote_found');
    await t.tap(find.byTooltip('Devices'));
    await t.pumpAndSettle();
    await shot(t, 'remote_devices');
    await t.runAsync(() => t.tap(find.text('Refresh')));
    await t.pumpAndSettle();
    expect(find.text('Refreshing…'), findsOneWidget);
    await shot(t, 'remote_refreshing');
    await until(() => !app.remote.refreshing);
    expect(find.text('Living room'), findsOneWidget);
    await t.runAsync(() => t.tap(find.text('Living room')));
    await until(() => app.remote.connected);
    expect(find.text('Controlling Living room'), findsOneWidget);
    expect(find.text('Far away'), findsOneWidget); // Not a song that is here.
    await shot(t, 'remote_controlling');

    await t.runAsync(() => t.tap(find.byTooltip('Pause').last));
    await until(() => !player.playing && !app.controls.playing);
    await play(t, 'Three');
    await until(() => player.current!.path == 'Three.mp3');
    expect(app.player.hasSong, isFalse);
    await t.runAsync(() => t.tap(find.byTooltip('Mute')));
    await until(() => volume.value == 0);
    expect(app.volume.value, 100);

    // The same on a phone.
    t.view.physicalSize = const Size(390, 800);
    await t.pumpAndSettle();
    await shot(t, 'remote_phone');
    await t.tap(
      find.descendant(of: find.byType(PlayerBar), matching: find.text('Three')),
    );
    await t.pumpAndSettle();
    expect(find.byTooltip('Unmute'), findsOneWidget);
    await shot(t, 'remote_phone_open');
    await t.tap(find.text('Controlling Living room').last);
    await t.pumpAndSettle();
    await t.runAsync(() => t.tap(find.text('This device')));
    await t.pumpAndSettle();
    expect(app.controls.elsewhere, isFalse);
    expect(find.text('Controlling Living room'), findsNothing);
    await shot(t, 'remote_phone_back');

    // It is closed there, so it is gone once this one asks.
    player.pause();
    remote.setVisible(false);
    await t.tap(find.byTooltip('Devices').last);
    await t.pumpAndSettle();
    expect(find.text('Living room'), findsOneWidget);
    await shot(t, 'remote_phone_devices');
    await t.runAsync(() => t.tap(find.text('Refresh')));
    await until(() => !app.remote.refreshing);
    expect(find.text('Living room'), findsNothing);
    await shot(t, 'remote_phone_gone');
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();

    await t.runAsync(() async {
      app.remote.dispose();
      remote.dispose();
      app.remote.secret.dispose();
      remote.secret.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await finish(t);
    player.save();
    there.deleteSync(recursive: true);
  });

  testWidgets('clears the player, and can undo it', (t) async {
    await start(t);
    await play(t, 'Two');
    app.player.addToQueue([app.library.find('One.mp3')!]);
    app.player.position.value = 700;
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4)); // The message about the queue.
    await t.pumpAndSettle();
    expect(find.byTooltip('Clear player').hitTestable(), findsNothing);
    await shot(t, 'clear_playing');
    app.player.pause();
    await t.pumpAndSettle();
    await shot(t, 'clear_before');
    await t.tap(find.byTooltip('Clear player'));
    await t.pumpAndSettle();
    expect(app.player.hasSong, isFalse);
    expect(app.player.playing, isFalse);
    expect(app.player.queue.queued, isEmpty);
    expect(find.byTooltip('Clear player'), findsNothing);
    expect(find.text('Two'), findsOneWidget); // Only in the list.
    await shot(t, 'clear_after');
    final again = PlayerController(
      FakeEngine(),
      app.library,
      '${dir.path}/.data',
    )..restore();
    expect(again.hasSong, isFalse);

    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(app.player.current!.path, 'Two.mp3');
    expect(app.player.playing, isFalse);
    expect(app.player.position.value, 700);
    expect(app.player.queue.queued, ['One.mp3']);

    // Undo leaves alone what was started since.
    final undo = app.player.clear();
    await play(t, 'Three');
    undo();
    expect(app.player.current!.path, 'Three.mp3');
    await finish(t);
  });

  testWidgets('a phone clears the player from the menu or by swiping', (
    t,
  ) async {
    platform.isPhone = true;
    addTearDown(() => platform.isPhone = false);
    await start(t, size: const Size(390, 800));
    final bar = find.byType(PlayerBar);
    final title = find.descendant(of: bar, matching: find.text('Two'));
    Future<void> playTwo() async {
      await t.tap(find.text('Two').first);
      await t.pumpAndSettle();
      expect(title, findsOneWidget);
    }

    await playTwo();
    await t.drag(title, const Offset(0, 60)); // Not while it plays.
    await t.pumpAndSettle();
    expect(app.player.hasSong, isTrue);
    await t.longPress(title);
    await t.pumpAndSettle();
    expect(find.text('Play next'), findsOneWidget);
    expect(find.text('Clear player'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('Pause'));
    await t.pumpAndSettle();
    await shot(t, 'phone_clear_before');
    await t.drag(title, const Offset(0, 25)); // Not far enough.
    await t.pumpAndSettle();
    expect(app.player.hasSong, isTrue);
    final swipe = await t.startGesture(t.getCenter(title));
    for (var i = 0; i < 6; i++) {
      await swipe.moveBy(const Offset(0, 10));
      await t.pump(const Duration(milliseconds: 50));
    }
    await shot(t, 'phone_clear_swipe');
    await swipe.up();
    await t.pumpAndSettle();
    expect(app.player.hasSong, isFalse);
    expect(title, findsNothing);
    await shot(t, 'phone_clear_after');
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(title, findsOneWidget);

    await t.longPress(title);
    await t.pumpAndSettle();
    await shot(t, 'phone_clear_menu');
    await t.tap(find.text('Clear player'));
    await t.pumpAndSettle();
    expect(app.player.hasSong, isFalse);

    await playTwo();
    expect(find.text('Undo'), findsNothing); // It would cover the player.
    app.player.pause();
    await t.tap(title); // Opens the full player, which closes by itself.
    await t.pumpAndSettle();
    await t.longPress(find.text('Two').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Clear player'));
    await t.pumpAndSettle();
    expect(app.player.hasSong, isFalse);
    expect(find.byType(BottomSheet), findsNothing);
    await finish(t);
  });

  testWidgets('searching filters and typing a space does not pause', (t) async {
    await start(t);
    await play(t, 'Two');
    await t.enterText(find.byType(TextField), 'cafe bjork');
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(app.player.playing, isTrue);
    expect(find.text('Café del Mar'), findsOneWidget);
    expect(find.text('Three'), findsNothing);
    await finish(t);
  });

  testWidgets('the player bar has the song menu and links the artist', (
    t,
  ) async {
    await start(t);
    await play(t, 'Café del Mar');
    await t.tap(find.text('Queue'));
    await t.pumpAndSettle();
    final bar = find.byType(PlayerBar);
    final title = find.descendant(of: bar, matching: find.text('Café del Mar'));
    Future<void> choose(String action) async {
      await t.tap(title, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      expect(find.text('Show in folder'), findsOneWidget);
      if (action == 'Add to queue') await shot(t, 'bar_menu');
      await t.tap(find.text(action));
      await t.pumpAndSettle();
    }

    await choose('Add to queue');
    expect(app.player.queue.queued, ['One.mp3']);
    await choose('Add to playlist…');
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Morning'),
      ),
    );
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(entries('Morning'), contains('One.mp3'));

    final line = find.descendant(
      of: bar,
      matching: find.textContaining('Björk', findRichText: true),
    );
    await t.tapAt(t.getTopLeft(line.last) + const Offset(8, 8));
    await t.pumpAndSettle();
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'artist:"Björk"');
    expect(find.byTooltip('Play Café del Mar'), findsNothing); // It's playing.
    expect(find.byTooltip('Pause Café del Mar'), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    await shot(t, 'bar_artist');
    await finish(t);
  });

  testWidgets('dragging the playing song onto a playlist adds it', (t) async {
    await start(t);
    await play(t, 'Two');
    await t.tap(find.text('Queue'));
    await t.pumpAndSettle();
    final title = find.descendant(
      of: find.byType(PlayerBar),
      matching: find.text('Two'),
    );
    final g = await dragFrom(t, title, t.getCenter(find.text('Road trip')));
    await shot(t, 'bar_drag');
    await g.up();
    await t.pumpAndSettle();
    expect(entries('Road trip'), ['One.mp3', 'Two.mp3']);
    expect(app.player.current!.path, 'Two.mp3');
    await finish(t);
  });

  testWidgets('edits the title, artist and album of a song', (t) async {
    await start(t);
    await play(t, 'Two');
    Future<void> save() async {
      await t.tap(find.text('Save'));
      await t.pump();
      for (var i = 0; i < 200; i++) {
        if (find.text('Saving…').evaluate().isEmpty) break;
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pumpAndSettle();
    }

    Future<void> open(String title) async {
      await t.tap(find.text(title).first, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Edit details…'));
      await t.pumpAndSettle();
    }

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await open('Two');
    expect(t.widget<TextField>(fields.first).controller!.text, 'Two');
    await t.enterText(fields.at(0), 'Renamed');
    await t.enterText(fields.at(1), 'Someone');
    await t.enterText(fields.at(2), 'Somewhere');
    await shot(t, 'edit');
    await save();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Renamed'), findsNWidgets(2)); // The list and the player.
    final song = app.library.find('Two.mp3')!;
    expect(
      (song.title, song.artist, song.album),
      (
        'Renamed', 'Someone', 'Somewhere', //
      ),
    );
    expect(app.player.current, same(song));
    expect(entries('Morning'), contains('Two.mp3'));

    File('${dir.path}/Three.mp3').deleteSync();
    await open('Three');
    await t.enterText(fields.at(0), 'Gone');
    await save();
    expect(find.textContaining('Couldn\'t save'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    await finish(t);
  });

  testWidgets('ticks the playlists that songs are in', (t) async {
    await start(t);
    Finder tile(String name) => find.widgetWithText(CheckboxListTile, name);
    bool? ticked(String name) => t.widget<CheckboxListTile>(tile(name)).value;
    Future<void> open(String song) async {
      await t.tap(find.text(song), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text('Add to playlist…'));
      await t.pumpAndSettle();
    }

    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await open('Two');
    expect(ticked('Morning'), true);
    expect(ticked('Road trip'), false);
    await tap(tile('Morning'));
    await tap(tile('Road trip'));
    await tap(find.text('Cancel'));
    expect(entries('Morning'), contains('Two.mp3'));
    expect(entries('Road trip'), ['One.mp3']);

    // Out of one, into another, and into a new one, all at once.
    await open('Two');
    await tap(tile('Morning'));
    await tap(tile('Road trip'));
    await tap(find.text('New playlist'));
    await t.enterText(find.byType(TextField).last, 'Fresh');
    await tap(find.text('Create'));
    expect(ticked('Fresh'), true);
    await shot(t, 'add_to_playlist');
    await tap(find.text('Done'));
    expect(entries('Morning'), ['Three.mp3', 'Four.mp3']);
    expect(entries('Road trip'), ['One.mp3', 'Two.mp3']);
    expect(entries('Fresh'), ['Two.mp3']);

    // Morning has only two of these three; leaving that alone changes nothing.
    await t.tap(find.text('Four'), kind: PointerDeviceKind.mouse);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.tap(find.text('Two'), kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await t.pumpAndSettle();
    await open('Three');
    expect(ticked('Morning'), null);
    await tap(tile('Fresh'));
    await tap(tile('Fresh'));
    expect(ticked('Fresh'), isNot(null));
    await tap(find.text('Done'));
    expect(entries('Morning'), ['Three.mp3', 'Four.mp3']);
    await open('Three');
    await tap(tile('Morning'));
    if (ticked('Morning') != true) await tap(tile('Morning'));
    await tap(find.text('Done'));
    expect(entries('Morning'), ['Three.mp3', 'Four.mp3', 'Two.mp3']);
    await finish(t);
  });

  testWidgets('a shortcut adds the selected songs to playlists', (t) async {
    await start(t);
    final dialog = find.widgetWithText(AlertDialog, 'Add to playlist');
    for (final key in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft, // Cmd on a Mac.
    ]) {
      Future<void> press() async {
        await t.sendKeyDownEvent(key);
        await t.sendKeyEvent(LogicalKeyboardKey.keyP);
        await t.sendKeyUpEvent(key);
        await t.pumpAndSettle();
      }

      await t.tap(find.text('Two'), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      await press();
      expect(dialog, findsOneWidget);
      await press(); // Not twice.
      expect(dialog, findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();

      // Also while the search has the keyboard.
      await t.tap(find.byType(TextField).first);
      await t.pumpAndSettle();
      await press();
      expect(dialog, findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
    }
    await finish(t);
  });

  testWidgets('ticks playlists with the keyboard', (t) async {
    await start(t);
    for (var i = 1; i <= 12; i++) {
      app.playlists.create('Zoo $i');
    }
    await t.pumpAndSettle();
    await t.tap(find.text('Two'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Add to playlist…'));
    await t.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    Finder within(Type type) =>
        find.descendant(of: dialog, matching: find.byType(type));
    Finder tile(String name) => find.widgetWithText(CheckboxListTile, name);
    bool? ticked(String name) => t.widget<CheckboxListTile>(tile(name)).value;
    List<String> marked() => [
      for (final e in within(ListTile).evaluate())
        if ((e.widget as ListTile).tileColor != null)
          ((e.widget as ListTile).title! as Text).data!,
    ];
    Future<void> press(LogicalKeyboardKey key) async {
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
    }

    const down = LogicalKeyboardKey.arrowDown, up = LogicalKeyboardKey.arrowUp;
    const enter = LogicalKeyboardKey.enter;
    Future<void> search(String text) async {
      await t.enterText(within(TextField), text);
      await t.pumpAndSettle();
    }

    // Nothing is chosen for the user before they search.
    expect(marked(), isEmpty);
    await press(enter);
    await press(down);
    expect(marked(), ['New playlist']);
    await press(up);
    expect(marked(), ['New playlist']);

    await search('o');
    expect(marked(), ['Morning']);
    await press(down);
    expect(marked(), ['Road trip']);
    await press(enter);
    expect(ticked('Road trip'), true);
    await press(enter);
    expect(ticked('Road trip'), false);
    await press(enter);
    await shot(t, 'playlists_keyboard');

    // The row is scrolled to, and the end is the end.
    for (var i = 0; i < 20; i++) {
      await press(down);
    }
    final last = marked().single;
    final list = t.getRect(within(SingleChildScrollView).last);
    final row = t.getRect(tile(last));
    expect(row.bottom, lessThanOrEqualTo(list.bottom + 0.1));
    expect(row.top, greaterThanOrEqualTo(list.top));
    await press(enter);
    expect(ticked(last), true);

    // A click doesn't take the keyboard away.
    await search('morn');
    expect(marked(), ['Morning']);
    await t.tap(tile('Morning'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(ticked('Morning'), false);
    await press(enter);
    expect(ticked('Morning'), true);

    // One that isn't there can be made.
    await search('Fresh');
    expect(marked(), ['New playlist']);
    await press(enter);
    await t.tap(find.text('Create'));
    await t.pumpAndSettle();
    expect(ticked('Fresh'), true);
    expect(marked(), isEmpty);
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(entries('Road trip'), ['One.mp3', 'Two.mp3']);
    expect(entries(last), ['Two.mp3']);
    expect(entries('Fresh'), ['Two.mp3']);
    expect(entries('Morning'), contains('Two.mp3'));
    await finish(t);
  });

  testWidgets('asks before updating', (t) async {
    await start(t);
    expect(find.text('Update available'), findsNothing);
    final updater = Updater(
      version: '1.0.0',
      asset: 'x',
      dataDir: dir.path,
      install: (_) async => true,
    );
    app.updater = updater;
    await t.tap(find.text('Queue')); // Shows the page again.
    await t.pumpAndSettle();
    updater
      ..latest = '1.1.0'
      ..page = Uri.parse('https://github.com/a/b/releases/tag/v1.1.0')
      ..download = Uri.parse(
        'https://github.com/a/b/releases/download/v1.1.0/music-player.zip',
      )
      ..stage = UpdateStage.available
      ..setAutomatic(false);
    await t.tap(find.text('Songs').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Update available'));
    await t.pumpAndSettle();
    expect(find.textContaining('You have 1.0.0.'), findsOneWidget);
    await shot(t, 'update');
    final opened = <Object?>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('music_player/windows'),
      (call) async {
        if (call.method == 'openLink') opened.add(call.arguments);
        return true;
      },
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(find.text('${updater.page}')));
    await t.pumpAndSettle();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await mouse.removePointer();
    await t.tap(find.text('${updater.page}'));
    expect(opened, ['https://github.com/a/b/releases/tag/v1.1.0']);
    updater
      ..stage = UpdateStage.downloading
      ..progress = 0.4
      ..notifyListeners();
    await t.pump();
    expect(find.text('Downloading from'), findsOneWidget);
    expect(find.text('${updater.download}'), findsOneWidget);
    await shot(t, 'update_downloading');
    updater
      ..stage = UpdateStage.available
      ..notifyListeners();
    await t.pump();
    await t.tap(find.text('Later'));
    await t.pumpAndSettle();
    expect(updater.stage, UpdateStage.available);
    await t.tap(find.byTooltip('Library and settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings…'));
    await t.pumpAndSettle();
    expect(find.text('Version 1.0.0. 1.1.0 is available.'), findsOneWidget);
    expect(find.text('${updater.page}'), findsOneWidget);
    await shot(t, 'update_settings');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    await finish(t);
    updater.dispose();
  });

  testWidgets('likes songs', (t) async {
    await start(t);
    await play(t, 'Two');
    expect(find.text('Liked'), findsNothing);
    await t.tap(
      find.descendant(
        of: find.byType(PlayerBar),
        matching: find.byTooltip('Like'),
      ),
    );
    await t.pumpAndSettle();
    expect(entries('Liked'), ['Two.mp3']);
    expect(app.playlists.playlists.first.name, 'Liked');

    // Every row has a heart: Café del Mar, Four, Three.
    await t.tap(find.byTooltip('Like').at(1));
    await t.pumpAndSettle();
    expect(entries('Liked'), ['Two.mp3', 'Four.mp3']);
    await shot(t, 'liked');

    // Both hearts of the song follow.
    expect(find.byTooltip('Remove from Liked'), findsNWidgets(3));
    await t.tap(find.byTooltip('Remove from Liked').last);
    await t.pumpAndSettle();
    expect(entries('Liked'), ['Four.mp3']);
    expect(find.byTooltip('Remove from Liked'), findsOneWidget);
    await t.tap(find.text('Two').first, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Like'), findsNothing); // Only the hearts do that.
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await finish(t);
  });

  testWidgets('artists and albums in a list are links', (t) async {
    await start(t);
    final field = find.byType(TextField);
    String typed() => t.widget<TextField>(field).controller!.text;
    final artist = find.text('Björk', findRichText: true);
    final album = find.textContaining('Album', findRichText: true).last;
    Future<void> click(Offset at) async {
      await t.tapAt(at, kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
    }

    Offset on(Finder f) => t.getTopLeft(f) + const Offset(8, 8);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(on(artist));
    await t.pumpAndSettle(); // Hangs if hovering keeps on rebuilding.
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await shot(t, 'list_artist');
    await mouse.removePointer();

    // Next to the name, and with Ctrl, a click still selects.
    await click(t.getTopLeft(artist) + const Offset(150, 8));
    expect(selected(t), {'Café del Mar'});
    await t.sendKeyDownEvent(LogicalKeyboardKey.control);
    await click(on(artist));
    await t.sendKeyUpEvent(LogicalKeyboardKey.control);
    expect(selected(t), isEmpty);
    expect(typed(), '');

    await click(on(artist));
    expect(typed(), 'artist:"Björk"');
    expect(find.text('Two'), findsNothing);

    // From a playlist, it shows all songs of the album.
    await t.tap(find.text('Road trip'));
    await t.pumpAndSettle();
    expect(typed(), '');
    await click(on(album));
    expect(typed(), startsWith('album:"'));
    expect(find.text('Café del Mar'), findsOneWidget);
    expect(find.text('Two'), findsNothing);
    expect(app.player.hasSong, isFalse);
    await finish(t);
  });

  testWidgets('clicking selects like a file manager', (t) async {
    await start(t);
    Future<void> click(String name, [LogicalKeyboardKey? key]) async {
      if (key != null) await t.sendKeyDownEvent(key);
      await t.tap(find.text(name), kind: PointerDeviceKind.mouse);
      if (key != null) await t.sendKeyUpEvent(key);
      await t.pumpAndSettle();
    }

    // Sorted by title: Café del Mar, Four, Three, Two.
    await click('Two');
    expect(app.player.hasSong, isFalse);
    expect(selected(t), {'Two'});
    await click('Four', LogicalKeyboardKey.shift);
    expect(selected(t), {'Two', 'Three', 'Four'});
    await shot(t, 'selected');
    await click('Three', LogicalKeyboardKey.shift);
    expect(selected(t), {'Two', 'Three'});
    await click('Café del Mar', LogicalKeyboardKey.control);
    await click('Three', LogicalKeyboardKey.control);
    expect(selected(t), {'Two', 'Café del Mar'});

    // A right-click on the selection acts on all of it.
    await t.tap(find.text('Two'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Add to queue'));
    await t.pumpAndSettle();
    expect(app.player.queue.queued, ['One.mp3', 'Two.mp3']);

    // Anywhere else it acts on that song alone.
    await t.tap(find.text('Four'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(selected(t), {'Four'});
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await t.sendKeyDownEvent(LogicalKeyboardKey.control);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.control);
    await t.pumpAndSettle();
    expect(selected(t), hasLength(4));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(selected(t), isEmpty);
    await finish(t);
  });

  testWidgets('keeps the selection while searching', (t) async {
    await start(t);
    Future<void> search(String text) async {
      await t.enterText(find.byType(TextField).first, text);
      await t.pumpAndSettle();
    }

    Future<void> add(String name) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.control);
      await t.tap(find.text(name).last, kind: PointerDeviceKind.mouse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.control);
      await t.pumpAndSettle();
    }

    Future<void> menu(String name, String action) async {
      await t.tap(find.text(name).last, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text(action));
      await t.pumpAndSettle();
    }

    await search('four');
    await add('Four');
    expect(find.textContaining('not shown'), findsNothing);
    await search('two');
    expect(selected(t), isEmpty);
    expect(find.text('1 selected, 1 not shown'), findsOneWidget);
    await add('Two');
    expect(find.text('2 selected, 1 not shown'), findsOneWidget);
    await shot(t, 'selected_hidden');
    await menu('Two', 'Add to queue'); // Also the one that isn't shown.
    expect(app.player.queue.queued, ['Four.mp3', 'Two.mp3']);
    await search('nothing like this');
    expect(find.text('2 selected, 2 not shown'), findsOneWidget);
    await search('');
    expect(selected(t), {'Two', 'Four'});
    expect(find.textContaining('not shown'), findsNothing);
    await search('three');
    await t.tap(find.text('Clear selection'));
    await search('');
    expect(selected(t), isEmpty);

    // In a playlist, the right songs are removed.
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    await search('two');
    await add('Two');
    await search('four');
    await add('Four');
    await menu('Four', 'Remove from playlist');
    expect(entries('Morning'), ['Three.mp3']);
    await finish(t);
  });

  Future<void> press(
    WidgetTester t,
    LogicalKeyboardKey key, {
    bool ctrl = false,
    bool shift = false,
    int repeats = 0,
  }) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.control);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.sendKeyDownEvent(key);
    for (var i = 0; i < repeats; i++) {
      await t.pump(const Duration(milliseconds: 30));
      await t.sendKeyRepeatEvent(key);
    }
    await t.sendKeyUpEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.control);
    await t.pump();
    await t.pump();
  }

  testWidgets('moves through songs with the keyboard', (t) async {
    await start(t);
    // Sorted by title: Café del Mar, Four, Three, Two. Nothing clicked yet.
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(selected(t), {'Café del Mar'});
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(selected(t), {'Four'});
    await press(t, LogicalKeyboardKey.end, shift: true);
    expect(selected(t), {'Four', 'Three', 'Two'});
    await press(t, LogicalKeyboardKey.arrowUp, shift: true);
    expect(selected(t), {'Four', 'Three'});
    await press(t, LogicalKeyboardKey.home);
    expect(selected(t), {'Café del Mar'});
    await press(t, LogicalKeyboardKey.enter);
    expect(app.player.current!.title, 'Café del Mar');

    // From the search into what it found.
    await press(t, LogicalKeyboardKey.keyF, ctrl: true);
    t.testTextInput.enterText('two');
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.end); // For the text.
    await press(t, LogicalKeyboardKey.enter);
    expect(selected(t), isEmpty);
    expect(app.player.current!.title, 'Café del Mar');
    await press(t, LogicalKeyboardKey.keyF, ctrl: true);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(selected(t), {'Two'});
    await press(t, LogicalKeyboardKey.enter);
    expect(app.player.current!.path, 'Two.mp3');
    await finish(t);
  });

  testWidgets('scrolls long lists with the keyboard', (t) async {
    await start(t);
    File('${dir.path}/Playlists/Long.m3u8').writeAsStringSync(
      [for (var i = 0; i < 100; i++) '#EXTINF:1,Song $i\n../$i.mp3\n'].join(),
    );
    app.playlists.reload();
    await t.pumpAndSettle();
    await t.tap(find.text('Long'));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.pageDown);
    await press(t, LogicalKeyboardKey.pageDown);
    expect(find.text('Song 0'), findsNothing);
    await press(t, LogicalKeyboardKey.end);
    expect(find.text('Song 99').hitTestable(), findsOneWidget);
    await press(t, LogicalKeyboardKey.pageUp);
    await press(t, LogicalKeyboardKey.pageUp);
    expect(find.text('Song 99'), findsNothing);
    await press(t, LogicalKeyboardKey.home);
    expect(find.text('Song 0').hitTestable(), findsOneWidget);

    // A held key takes the song along, and the list with it.
    await press(t, LogicalKeyboardKey.arrowDown, ctrl: true, repeats: 30);
    expect(find.text('Song 0').hitTestable(), findsOneWidget);
    expect(find.text('Song 1'), findsNothing);
    final list = app.playlists.named('Long')!.entries;
    expect(list.indexWhere((e) => e.path == '0.mp3'), 31);
    await finish(t);
    expect(entries('Long').indexOf('0.mp3'), 31);
  });

  testWidgets('sorts a playlist by its columns without changing it', (t) async {
    await start(t);
    app.playlists.now = () => DateTime(2020, 5, 6, 17, 8);
    app.playlists.add(app.playlists.named('Morning')!, [
      app.library.find('One.mp3')!, // Its title is Café del Mar.
    ]);
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    List<String> shown() {
      final names = ['Café del Mar', 'Two', 'Three', 'Four'];
      double y(String name) => t.getTopLeft(find.text(name)).dy;
      return names..sort((a, b) => y(a).compareTo(y(b)));
    }

    final file = File('${dir.path}/Playlists/Morning.m3u8');
    final before = file.readAsStringSync();
    final own = ['Two', 'Three', 'Four', 'Café del Mar'];
    final byTitle = ['Café del Mar', 'Four', 'Three', 'Two'];
    expect(shown(), own);
    expect(find.text('2020-05-06 17:08'), findsOneWidget);

    Future<void> click(String column) async {
      await t.tap(find.text(column));
      await t.pumpAndSettle();
    }

    await click('Title');
    expect(shown(), byTitle);
    await shot(t, 'sorted');
    await click('Title');
    expect(shown(), byTitle.reversed);
    await click('Title');
    expect(shown(), own);
    await click('Date added'); // The newest first.
    expect(shown(), own);
    await click('Date added');
    expect(shown(), ['Café del Mar', 'Two', 'Three', 'Four']);

    // The others are sorted by themselves.
    await t.tap(find.text('Songs').first);
    await t.pumpAndSettle();
    await click('Title');
    await click('Title');
    expect(shown(), byTitle.reversed);
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    expect(shown(), ['Café del Mar', 'Two', 'Three', 'Four']);

    // Playing follows what is shown, and songs can't be moved.
    await click('Title');
    await t.tap(find.byTooltip('Play all'));
    await t.pumpAndSettle();
    expect(app.player.current!.path, 'One.mp3');
    app.player.clear();
    await t.pumpAndSettle();
    await t.tap(find.text('Four'));
    await press(t, LogicalKeyboardKey.arrowUp, ctrl: true);
    expect(find.textContaining('own order to move songs'), findsOneWidget);
    expect(file.readAsStringSync(), before);

    // Removing takes out the right one.
    await press(t, LogicalKeyboardKey.delete);
    expect(entries('Morning'), ['Two.mp3', 'Three.mp3', 'One.mp3']);

    // The menu does the same.
    await t.tap(find.byTooltip('Sort'));
    await t.pumpAndSettle();
    await shot(t, 'sort_menu');
    await t.tap(find.text('Playlist order'));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.text('Two')).dy,
      lessThan(t.getTopLeft(find.text('Café del Mar')).dy),
    );
    await finish(t);
  });

  testWidgets('shortcuts act on the selected songs', (t) async {
    await start(t);
    await press(t, LogicalKeyboardKey.keyL, ctrl: true);
    expect(find.text('Select a song first'), findsOneWidget);
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.end); // Two, Three, Four.
    await press(t, LogicalKeyboardKey.arrowUp, ctrl: true);
    await press(t, LogicalKeyboardKey.home, ctrl: true);
    expect(entries('Morning'), ['Four.mp3', 'Two.mp3', 'Three.mp3']);
    expect(selected(t), {'Four'});
    await press(t, LogicalKeyboardKey.keyL, ctrl: true);
    expect(entries('Liked'), ['Four.mp3']);
    await press(t, LogicalKeyboardKey.enter, shift: true);
    expect(app.player.queue.queued, ['Four.mp3']);
    await press(t, LogicalKeyboardKey.delete);
    expect(entries('Morning'), ['Two.mp3', 'Three.mp3']);
    await press(t, LogicalKeyboardKey.arrowDown); // Goes on from there.
    expect(selected(t), {'Three'});
    await press(t, LogicalKeyboardKey.f2);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await press(t, LogicalKeyboardKey.delete); // Not for the list now.
    expect(entries('Morning'), ['Two.mp3', 'Three.mp3']);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();

    final volume = app.volume.value;
    await press(
      t,
      LogicalKeyboardKey.arrowDown,
      ctrl: true,
      shift: true,
      repeats: 3,
    );
    expect(app.volume.value, volume - 20);
    await finish(t);
  });

  testWidgets('shortcuts can be changed', (t) async {
    await start(t);
    app.shortcuts.open(dir.path);
    await t.tap(find.byTooltip('Library and settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings…'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Keyboard shortcuts'));
    await t.tap(find.text('Keyboard shortcuts'));
    await t.pumpAndSettle();
    await shot(t, 'shortcuts');
    await t.tap(find.text('Ctrl+M'));
    await t.pumpAndSettle();
    expect(find.text('Press keys…'), findsOneWidget);
    await press(t, LogicalKeyboardKey.home);
    expect(find.textContaining('always does the same'), findsOneWidget);
    await press(t, LogicalKeyboardKey.keyR, ctrl: true);
    await t.pumpAndSettle();
    expect(find.textContaining('Ctrl+R was "Repeat"'), findsOneWidget);
    await shot(t, 'shortcuts_changed');
    await t.tap(find.text('Ctrl+S'));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.escape); // Only stops the change.
    await t.pumpAndSettle();
    expect(find.text('Ctrl+S'), findsOneWidget);
    await t.tap(find.text('Done').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(
      File('${dir.path}/Config/shortcuts.txt').readAsLinesSync(),
      unorderedEquals(['mute = Ctrl+R', 'repeat =']),
    );
    await press(t, LogicalKeyboardKey.keyR, ctrl: true);
    expect(app.volume.value, 0);
    await finish(t);
    app.shortcuts.dispose();
  });

  testWidgets('dragging a playlist moves it', (t) async {
    await start(t);
    final to = t.getCenter(find.text('Road trip')) + const Offset(0, 25);
    final g = await dragFrom(t, find.text('Morning'), to);
    await t.pumpAndSettle();
    await shot(t, 'drag_playlist');
    await g.up();
    await t.pumpAndSettle();
    expect(app.playlists.playlists.map((p) => p.name), [
      'Road trip',
      'Morning',
    ]);
    // And back up, above the first one.
    final top = t.getCenter(find.text('Road trip')) - const Offset(0, 8);
    final back = await dragFrom(t, find.text('Morning'), top);
    await back.up();
    await t.pumpAndSettle();
    expect(app.playlists.playlists.first.name, 'Morning');
    await finish(t);
  });

  testWidgets('dropping a song twice adds it once', (t) async {
    await start(t);
    for (var i = 0; i < 2; i++) {
      final g = await dragFrom(
        t,
        find.text('Three'),
        t.getCenter(find.text('Road trip')),
      );
      await g.up();
      await t.pumpAndSettle();
    }
    expect(entries('Road trip'), ['One.mp3', 'Three.mp3']);
    expect(find.text('Already in Road trip'), findsOneWidget);
    await finish(t);
  });

  testWidgets('a phone selects with checkboxes', (t) async {
    platform.isPhone = true;
    addTearDown(() => platform.isPhone = false);
    await start(t, size: const Size(390, 800));
    await t.longPress(find.text('Two'));
    await t.pumpAndSettle();
    await t.tap(find.text('Select'));
    await t.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(4));
    await t.tap(find.text('Four'));
    await t.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'two');
    await t.pumpAndSettle();
    expect(find.text('2 selected, 1 not shown'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '');
    await t.pumpAndSettle();
    expect(app.player.hasSong, isFalse);
    await shot(t, 'phone_select');
    await t.tap(find.byTooltip('Add to queue'));
    await t.pumpAndSettle();
    expect(app.player.queue.queued, ['Four.mp3', 'Two.mp3']);
    expect(find.byType(Checkbox), findsNothing);
    await t.tap(find.text('Three')); // Taps play again.
    await t.pumpAndSettle();
    expect(app.player.current!.path, 'Three.mp3');

    // Playlists have a handle to move them by.
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    await shot(t, 'phone_playlists');
    final g = await t.startGesture(
      t.getCenter(find.byIcon(Icons.drag_handle_rounded).first),
    );
    await t.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, 15));
      await t.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(app.playlists.playlists.first.name, 'Road trip');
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

  testWidgets('a long drag speeds up', (t) async {
    await start(t);
    final songs = [
      for (var i = 0; i < 100; i++) Song(path: '$i.mp3', title: 'Song $i'),
    ];
    app.playlists.create('Long', songs);
    await t.pumpAndSettle();
    await t.tap(find.text('Long'));
    await t.pumpAndSettle();
    final scroll = t
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(SongList),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await t.pumpAndSettle();
    final list = t.getRect(find.byType(SongList));

    /// Frames of 1/60 s until the list stops at the top.
    Future<int> toTop(TestGesture g) async {
      for (var n = 0; n < 2000; n++) {
        if (scroll.pixels == 0) return n;
        await t.pump(const Duration(microseconds: 16667));
      }
      return -1;
    }

    // Far above the list: at the top in less than two seconds.
    final at = Offset(list.center.dx, 60);
    var g = await dragFrom(t, find.text('Song 99'), at);
    expect(await toTop(g), inInclusiveRange(30, 120));
    await t.pump();
    await shot(t, 'long_drag');
    await g.up(); // Still above the list.
    await t.pumpAndSettle();
    expect(entries('Long').take(3), ['99.mp3', '0.mp3', '1.mp3']);

    // Just inside the edge it is slow enough to aim, at first.
    scroll.jumpTo(1000);
    await t.pumpAndSettle();
    g = await dragFrom(
      t,
      find.text('Song 25'),
      Offset(list.center.dx, list.top + 30 + 30),
    );
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(microseconds: 16667));
    }
    final moved = 1000 - scroll.pixels;
    expect(moved, inInclusiveRange(20, 250));

    // The line follows the list though the mouse is still. To the side there
    // is nowhere to land.
    final before = entries('Long');
    await g.moveTo(const Offset(100, 650));
    await t.pump();
    final stopped = scroll.pixels;
    await t.pump(const Duration(milliseconds: 100));
    expect(scroll.pixels, stopped);
    await g.up();
    await t.pumpAndSettle();
    expect(entries('Long'), before);
    await finish(t);
  });

  testWidgets('exports and imports playlists and settings', (t) async {
    await start(t);
    // Stands in for the system's file dialogs.
    String? answer = '${dir.path}/backup.zip';
    const system = MethodChannel('music_player/windows');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      system,
      (call) async => call.method.startsWith('pick') ? answer : null,
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        system,
        null,
      ),
    );
    Future<void> menu(String item) async {
      await t.tap(find.byTooltip('Library and settings'));
      await t.pumpAndSettle();
      if (item.startsWith('Export')) await shot(t, 'backup_menu');
      await t.tap(find.text(item));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await t.pump(const Duration(milliseconds: 300));
      }
    }

    app.setAccent(Accent.green);
    app.setHideSong(true);
    await menu('Export playlists and settings…');
    expect(find.text('Playlists and settings exported'), findsOneWidget);

    app.setAccent(Accent.purple);
    app.setHideSong(false);
    app.playlists.delete(app.playlists.named('Road trip')!);
    app.playlists.removeAt(app.playlists.named('Morning')!, {0});
    await menu('Import playlists and settings…');
    expect(find.textContaining('1 playlist here differs'), findsOneWidget);
    await shot(t, 'backup_import');
    await t.tap(find.text('Replace'));
    await t.pumpAndSettle();
    expect(entries('Morning'), ['Two.mp3', 'Three.mp3', 'Four.mp3']);
    expect(entries('Road trip'), ['One.mp3']);
    expect(app.accent.value, Accent.green);
    expect(app.player.songHidden, isTrue);

    answer = '${dir.path}/One.mp3';
    await menu('Import playlists and settings…');
    expect(find.textContaining('isn\'t a Music Player export'), findsOneWidget);
    answer = null;
    await menu('Import playlists and settings…');
    expect(find.byType(AlertDialog), findsNothing);
    await finish(t);
  });

  testWidgets('shows a hand over anything clickable', (t) async {
    await start(t);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    Future<Uint8List> pixels() async => (await t.runAsync(() async {
      final b = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final data = await (await b.toImage()).toByteData();
      return data!.buffer.asUint8List();
    }))!;
    Future<void> cursor(Finder f, [MouseCursor? want]) async {
      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      final before = await pixels();
      await mouse.moveTo(t.getCenter(f.first));
      await t.pumpAndSettle();
      final after = await pixels();
      var changed = 0;
      for (var i = 0; i < after.length; i++) {
        if ((after[i] - before[i]).abs() >= 12) changed++;
      }
      expect(changed, greaterThan(300), reason: 'no hover effect on $f');
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        want ?? SystemMouseCursors.click,
        reason: '$f',
      );
    }

    await cursor(find.text('Morning'));
    await cursor(find.text('Queue'));
    await cursor(find.byTooltip('Import from YouTube or Spotify'));
    await cursor(find.byTooltip('Play all'));
    await cursor(find.text('Two'), SystemMouseCursors.basic); // Only selects.
    expectRoom(t, find.text('Artist'), InkWell);
    expectRoom(t, find.byIcon(Icons.schedule_rounded), InkWell);
    // Still right above what is in the column.
    expect(
      t.getTopLeft(find.text('Title')).dx,
      t.getTopLeft(find.text('Two')).dx,
    );

    await t.tap(find.text('Two'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await cursor(find.text('Add to queue'));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.text('Morning'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await cursor(find.text('Rename'));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Sort'));
    await t.pumpAndSettle();
    await cursor(find.text('Newest files first'));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Library and settings'));
    await t.pumpAndSettle();
    await cursor(find.text('Refresh library'));
    await shot(t, 'hover_menu');
    await t.tap(find.text('Settings…'));
    await t.pumpAndSettle();
    expectRoom(t, find.text('Normalize volume'), ListTile);
    expectRoom(t, find.byType(Switch).first, ListTile);
    await cursor(find.byTooltip('Green'));
    await cursor(find.text('Normalize volume'));
    await cursor(find.byType(Switch));
    await cursor(find.text('Done'));
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    app.later.add(['A song']);
    await t.tap(find.text('Download later'));
    await t.pumpAndSettle();
    await cursor(find.text('Add'));
    await cursor(find.text('A song'));
    await cursor(find.byTooltip('Remove'));
    await shot(t, 'hover_remove');

    // These light up less, or not at all.
    void at(Finder f, [MouseCursor want = SystemMouseCursors.click]) => expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      want,
      reason: '$f',
    );
    Future<void> over(Finder f, [MouseCursor? want]) async {
      await mouse.moveTo(t.getCenter(f.first));
      await t.pumpAndSettle();
      at(f, want ?? SystemMouseCursors.click);
    }

    await t.tap(find.text('Songs').first);
    await t.pumpAndSettle();
    await over(find.text('Artist'));
    await over(find.byIcon(Icons.schedule_rounded));
    app.player.playAll(app.library.songs);
    await t.tap(find.text('Queue'));
    await t.pumpAndSettle();
    await over(find.byIcon(Icons.drag_handle), SystemMouseCursors.grab);

    // A narrow window has the tabs at the bottom.
    t.view.physicalSize = const Size(500, 720);
    await t.pumpAndSettle();
    for (final tab in ['Songs', 'Playlists', 'Queue', 'Download later']) {
      final label = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(tab),
      );
      await over(label);
      await t.tap(label);
      await t.pumpAndSettle();
      final bar = t.widget<NavigationBar>(find.byType(NavigationBar));
      expect((bar.destinations[bar.selectedIndex] as dynamic).label, tab);
    }
    await mouse.removePointer();
    await finish(t);
  });

  testWidgets('opens and searches songs on YouTube', (t) async {
    await start(t);
    final opened = <Object?>[];
    var works = true;
    const system = MethodChannel('music_player/windows');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(system, (call) async {
      if (call.method == 'openLink') opened.add(call.arguments);
      return works;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(system, null));

    Future<void> choose(String song, String action) async {
      await t.tap(find.textContaining(song).first, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await t.tap(find.text(action));
      await t.pumpAndSettle();
    }

    await choose('Café del Mar', 'Search for alternative');
    await t.tap(find.text('Four').first, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Open on YouTube'), findsNothing); // No ID in its name.
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    File('test/fixtures/untagged_cbr.mp3')
        .copySync('${dir.path}/Tune [dQw4w9WgXcQ].mp3');
    await t.runAsync(app.library.refresh);
    await t.pumpAndSettle();
    await choose('Tune', 'Open on YouTube');
    works = false;
    await choose('Tune', 'Search for alternative');
    expect(find.text('Couldn\'t open the browser'), findsOneWidget);
    const youtube = 'https://www.youtube.com';
    expect(opened, [
      '$youtube/results?search_query=Caf%C3%A9+del+Mar+Bj%C3%B6rk',
      '$youtube/watch?v=dQw4w9WgXcQ',
      '$youtube/results?search_query=Tune',
    ]);
    await finish(t);
  });

  testWidgets('notes songs to download later', (t) async {
    await start(t);
    final opened = <Object?>[];
    const system = MethodChannel('music_player/windows');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(system, (call) async {
      if (call.method == 'openLink') opened.add(call.arguments);
      return call.method == 'openLink' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(system, null));

    await t.tap(find.text('Download later'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Simon & Garfunkel #1?');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'that song from the café');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.textContaining('Already downloaded'), findsNothing);
    app.later.add(['cafe del mar bjork']);
    await t.pumpAndSettle();
    expect(find.text('Already downloaded:'), findsOneWidget);
    await shot(t, 'later');
    // Close to the name, however wide the window is.
    final name = t.getRect(find.text('cafe del mar bjork'));
    final remove = t.getRect(find.byTooltip('Remove').last);
    expect(name.left - remove.right, inInclusiveRange(0, 24));
    // And level with it, although this song has a second line.
    expect(remove.center.dy, moreOrLessEquals(name.center.dy, epsilon: 1));

    // Only the names can be clicked, not the row around them.
    final typed = t.getRect(find.text('cafe del mar bjork'));
    await t.tapAt(typed.centerRight + const Offset(60, 0));
    await t.tap(find.text('Already downloaded:'));
    await t.pumpAndSettle();
    expect(opened, isEmpty);
    expect(app.player.current, null);
    await t.tap(find.text('Björk - Café del Mar'));
    await t.pumpAndSettle();
    expect(app.player.current!.title, 'Café del Mar');
    expect(opened, isEmpty);
    app.later.remove('cafe del mar bjork');
    await t.pumpAndSettle();

    await t.tap(find.text('Simon & Garfunkel #1?'));
    await t.pumpAndSettle();
    final link = Uri.parse(opened.single! as String);
    expect(link.origin + link.path, 'https://www.youtube.com/results');
    expect(link.queryParameters, {'search_query': 'Simon & Garfunkel #1?'});
    expect(link.fragment, isEmpty);

    await t.tap(find.byTooltip('Remove').first);
    await t.pumpAndSettle();
    expect(app.later.songs, ['that song from the café']);
    await finish(t);
  });

  testWidgets('offers failed downloads for later', (t) async {
    await start(t);
    app.importer.failures.addAll([
      (title: 'Artist - One (Official Video)', reason: 'Not available'),
      (title: 'Artist - Two', reason: 'Blocked in your country'),
      (title: '[Private video]', reason: 'Private video'),
    ]);
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    expect(find.textContaining('no name for 1 video'), findsOneWidget);
    await shot(t, 'import_failed');
    await t.enterText(
      find.byType(TextField).last,
      'https://youtu.be/video000001\n'
      'https://www.youtube.com/playlist?list=PLabc '
      'https://www.youtube.com/playlist?list=PLdef',
    );
    await t.pumpAndSettle();
    expect(find.text('3 links'), findsOneWidget);
    expect(find.text('Create 2 playlists too'), findsOneWidget);
    await shot(t, 'import_links');

    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(app.later.songs, ['Artist - One', 'Artist - Two']);
    expect(find.text('Added to your Download later list.'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
    await finish(t);
  });

  testWidgets('offers the playlists in a CSV file', (t) async {
    await start(t);
    final csv = File('${dir.path}/export.csv')
      ..writeAsStringSync(
        'Track name,Artist name,Album,Playlist name,Type,ISRC,Spotify - id\n'
        'One,A,,Summer,Playlist,,1\nTwo,A,,Summer,Playlist,,2\n'
        'Three,A,,Winter,Playlist,,3\n',
      );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('music_player/windows'),
      (call) async => call.method == 'pickSongList' ? csv.path : null,
    );
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.text('Choose file…'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pumpAndSettle();
    expect(
      find.text('2 of 2 playlists from files, with 3 songs'),
      findsOneWidget,
    );
    expect(find.text('Create 2 playlists too'), findsOneWidget);
    expectRoom(t, find.text('Summer'), ListTile);
    expectRoom(t, find.text('2 songs'), ListTile);
    expectRoom(t, find.byType(Switch), ListTile);
    await t.tap(find.text('Winter'));
    await t.pumpAndSettle();
    expect(
      find.text('1 of 2 playlists from files, with 2 songs'),
      findsOneWidget,
    );
    await shot(t, 'import_csv');
    await t.tap(find.text('Clear'));
    await t.pumpAndSettle();
    expect(find.text('Choose file…'), findsOneWidget);
    await finish(t);
  });

  testWidgets('takes a link to a song on Spotify', (t) async {
    await start(t);
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField).last,
      'https://open.spotify.com/track/3f9RZbFJrmttvXYwiwqDlb?si=x',
    );
    await t.pumpAndSettle();
    expect(find.textContaining('looked up on YouTube'), findsOneWidget);
    expect(find.textContaining('Create a playlist'), findsNothing);
    await shot(t, 'import_spotify_song');
    await finish(t);
  });

  testWidgets('offers an account for Spotify playlists only if needed', (
    t,
  ) async {
    await start(t);
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField).last,
      'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=x',
    );
    await t.pumpAndSettle();
    expect(find.text('Create a playlist too'), findsOneWidget);
    expect(find.textContaining('looked up on YouTube'), findsOneWidget);
    expect(find.text('Connect…'), findsNothing);
    await shot(t, 'import_spotify');

    app.importer
      ..problem =
          '"Mix" has 150 songs, but without an account Spotify only '
          'shows 100. Connect Spotify to import them all.'
      ..needsAccount = true;
    await t.enterText(
      find.byType(TextField).last,
      'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M',
    );
    await t.pumpAndSettle();
    await shot(t, 'import_spotify_long');
    await t.tap(find.text('Connect…'));
    await t.pumpAndSettle();
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await t.tap(find.text('http://127.0.0.1:8000/callback'));
    await t.pumpAndSettle();
    expect(copied, 'http://127.0.0.1:8000/callback');
    expect(find.textContaining('(copied)'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'nope');
    await t.tap(find.text('Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining('isn\'t a client ID'), findsOneWidget);
    await shot(t, 'connect_spotify');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.text('Connect Spotify'), findsNothing);
    await finish(t);
  });

  testWidgets('adds a finished import to a playlist', (t) async {
    await start(t);
    for (final n in [1, 2]) {
      File('test/fixtures/untagged_cbr.mp3')
          .copySync('${dir.path}/New $n [video00000$n].mp3');
    }
    await t.runAsync(app.library.refresh);
    app.importer.ids = ['video000002', 'video000001', 'videofailed'];
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    expect(find.textContaining('Imported 2 songs'), findsOneWidget);
    await shot(t, 'import_done');
    await t.tap(find.text('Add to playlist…'));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.text('Road trip'),
      ),
    );
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(entries('Road trip'), [
      'One.mp3', 'New 2 [video000002].mp3', 'New 1 [video000001].mp3', //
    ]);
    await finish(t);
  });

  /// Lets what happens outside of the test's own time come to an end.
  Future<void> settle(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await t.pumpAndSettle();
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  testWidgets('searches for a song to download, and imports it', (t) async {
    await start(t);
    var searches = 0;
    var asked = '';
    app.importer.startProcess =
        (
          tool,
          args, {
          workingDirectory,
          environment,
          includeParentEnvironment = true,
          runInShell = false,
          mode = ProcessStartMode.normal,
        }) {
          if (args.contains('--dump-single-json')) {
            searches++;
            asked = args.last;
          }
          return fakeYoutube(tool, args, workingDirectory: workingDirectory);
        };
    await t.tap(find.text('Download later'));
    app.later.add(['cafe del mar']);
    await t.pumpAndSettle();
    await shot(t, 'later_search_button');
    await t.tap(find.byTooltip('Search and import'));
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    expect(find.text('4:11'), findsOneWidget);
    expect(find.text('1:02:03'), findsOneWidget);
    await shot(t, 'search_youtube');
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(find.text('YouTube Music')));
    await t.pumpAndSettle();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await mouse.removePointer();
    const said = '[youtube:search] Downloading page 1';
    expect(find.text(said), findsNothing);
    await t.tap(find.text('Show log'));
    await t.pumpAndSettle();
    expect(find.text(said), findsOneWidget);
    await shot(t, 'search_log');
    await t.tap(find.text('Hide log'));
    await t.pumpAndSettle();

    await t.tap(find.text('YouTube Music'));
    await t.pump();
    await settle(t, () => shows('Björk & Friends · Late Nights'));
    expect(app.searchMusic, isTrue);
    await shot(t, 'search_music');
    // Going back shows what was found before.
    await t.tap(find.text('YouTube'));
    await t.pumpAndSettle();
    expect(searches, 2);

    // The text can be changed. What was found for the old one is forgotten.
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(t.widget<TextField>(field).controller!.text, 'cafe del mar');
    await t.enterText(field, 'cafe del mar studio');
    await t.tap(find.byTooltip('Search'));
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    expect((searches, asked), (3, 'ytsearch10:cafe del mar studio'));
    await shot(t, 'search_changed');
    // Switching over also searches for what is there now.
    await t.enterText(field, 'mar');
    await t.tap(find.text('YouTube Music'));
    await t.pump();
    await settle(t, () => shows('Björk & Friends · Late Nights'));
    expect(searches, 4);
    expect(asked, contains('q=mar#'));
    // Enter searches too, but not for nothing.
    await t.tap(find.text('YouTube'));
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    expect((searches, asked), (5, 'ytsearch10:mar'));
    await t.enterText(field, ' ');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(searches, 5);
    await t.enterText(field, 'cafe');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    expect((searches, asked), (6, 'ytsearch10:cafe'));

    // One that fails can be followed by another try.
    await t.tap(find.text('Import').last);
    await t.pump();
    await settle(t, () => shows('Not available'));
    expect(find.text('ERROR: Not available'), findsOneWidget);
    await shot(t, 'search_failed');
    await t.tap(find.text('Import').first);
    await t.pump();
    await settle(t, () => shows('In your library · Björk'));
    expect(app.imported.single.path, contains('result00001'));
    expect(app.replacing.value, null);
    await finish(t);
  });

  testWidgets('searches for any song, and imports it', (t) async {
    await start(t);
    final asked = <String>[];
    app.importer.startProcess =
        (
          tool,
          args, {
          workingDirectory,
          environment,
          includeParentEnvironment = true,
          runInShell = false,
          mode = ProcessStartMode.normal,
        }) {
          if (args.contains('--dump-single-json')) asked.add(args.last);
          return fakeYoutube(tool, args, workingDirectory: workingDirectory);
        };
    await t.tap(find.byTooltip('Search for a song to import'));
    await t.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    // Ready to type in.
    expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await shot(t, 'search_empty');
    // Nothing is searched for until there is some text.
    await t.tap(find.text('YouTube Music'));
    await t.pumpAndSettle();
    await t.tap(find.text('YouTube'));
    await t.pumpAndSettle();
    expect(asked, isEmpty);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await t.enterText(field, 'cafe del mar');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    expect(asked, ['ytsearch10:cafe del mar']);
    await t.tap(find.text('Import').first);
    await t.pump();
    await settle(t, () => shows('In your library · Björk'));
    final song = app.imported.single;
    expect(song.path, contains('result00001'));
    expect(app.later.songs, isEmpty);
    await shot(t, 'search_imported');

    // What was imported can be played and found right there.
    expect(app.player.hasSong, isFalse);
    await t.tap(find.byTooltip('Play').last);
    await t.pumpAndSettle();
    expect(app.player.current!.path, song.path);
    expect(app.player.playing, isTrue);
    final dialog = find.byType(AlertDialog);
    await t.tap(find.descendant(of: dialog, matching: find.byTooltip('Pause')));
    await t.pumpAndSettle();
    expect(app.player.playing, isFalse);
    await t.tap(find.byTooltip('Show in library'));
    await t.pumpAndSettle();
    expect(dialog, findsNothing);
    bool chosen(String title) => find
        .ancestor(
          of: find.text(title),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.color == Grays.selected,
          ),
        )
        .evaluate()
        .isNotEmpty;
    expect(chosen(song.title), isTrue);
    await shot(t, 'search_shown');

    // If the import was hidden, a message has the same buttons. The song is
    // shown from any page, whatever was searched for there.
    await t.enterText(find.byType(TextField).first, 'nothing');
    await t.tap(find.byTooltip('Search for a song to import'));
    await t.pumpAndSettle();
    await t.enterText(field, 'cafe');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await settle(t, () => shows('Café del Mar (Official Video)'));
    await t.tap(find.text('Import').first);
    await t.pump();
    await t.tap(find.text('Hide'));
    await t.pump();
    await settle(t, () => shows('Show in library'));
    await shot(t, 'search_hidden');
    final second = app.imported.single;
    expect(second.path, contains('result00002'));
    await t.tap(find.text('Show in library'));
    await t.pumpAndSettle();
    expect(chosen(second.title), isTrue);
    expect(find.text('Show in library'), findsNothing);
    await finish(t);
  });

  testWidgets('replaces a song with another version', (t) async {
    await start(t);
    app.importer.startProcess = fakeYoutube;
    Future<void> replace() async {
      await t.tap(find.text('Two').first, buttons: kSecondaryButton);
      await t.pumpAndSettle();
      await shot(t, 'replace_menu');
      await t.tap(find.text('Replace…'));
      await t.pump();
      await settle(t, () => shows('Café del Mar (Official Video)'));
      await shot(t, 'replace_search');
      await t.tap(find.text('Import').first);
      await t.pump();
      await settle(t, () => app.replacing.value != null);
    }

    await replace();
    await t.tap(find.text('New'));
    await t.pumpAndSettle();
    final added = app.player.current!.path;
    expect(added, contains('result00001'));
    await shot(t, 'replace_decide');
    await t.tap(find.text('Discard new'));
    await t.pump();
    await settle(t, () => app.library.find(added) == null);
    expect(find.text('Discard new'), findsNothing);
    expect(app.library.find('Two.mp3'), isNotNull);

    await t.pump(const Duration(seconds: 5)); // The message goes away.
    await t.pumpAndSettle();
    await replace();
    await t.tap(find.text('Keep new, delete original'));
    await t.pump();
    await settle(t, () => app.library.find('Two.mp3') == null);
    expect(entries('Morning').first, added);
    await shot(t, 'replace_done');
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
    await t.tap(find.text('Hide song outside the app'));
    await t.pumpAndSettle();
    expect(app.player.songHidden, isTrue);
    await shot(t, 'settings');
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    final wholeList = find.text('Import the whole playlist');
    await t.enterText(
      find.byType(TextField).last,
      'https://youtu.be/dQw4w9WgXcQ',
    );
    await t.pump();
    expect(wholeList, findsNothing);
    await t.enterText(
      find.byType(TextField).last,
      'https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLabc_-9',
    );
    await t.pump();
    expect(find.text('Create a playlist too'), findsNothing);
    await t.tap(wholeList);
    await t.pumpAndSettle();
    expect(find.text('Create a playlist too'), findsOneWidget);
    app.importer.log.addAll([
      '[youtube] dQw4w9WgXcQ: Downloading webpage',
      ' 42.0% of 3.10MiB at 5.21MiB/s',
    ]);
    await t.tap(find.text('Create a playlist too'));
    await t.pumpAndSettle();
    expect(find.textContaining('42.0%'), findsOneWidget);
    await shot(t, 'import');
    await finish(t);
  });

  /// Folders with playlists in them, and one that is archived.
  Future<void> addFolders(WidgetTester t) async {
    final store = app.playlists, songs = app.library.songs;
    store.create('Leg day', songs.take(3).toList(), 'Gym');
    store.create('Warm-up', songs.take(2).toList(), 'Gym');
    store.create('Café', songs.take(1).toList(), 'Relaxing');
    store.create('Summer 2019', songs, 'Gym');
    store.archive(store.named('Summer 2019')!);
    await t.pumpAndSettle();
  }

  testWidgets('groups playlists in folders', (t) async {
    await start(t);
    Future<void> tap(Finder f, {int buttons = kPrimaryButton}) async {
      await t.tap(f, buttons: buttons);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('New folder'));
    await t.enterText(find.byType(TextField).last, 'Gym');
    await tap(find.text('Create'));
    expect(find.text('0 playlists'), findsOneWidget);

    // By dragging, and with the menu.
    final g = await dragFrom(
      t,
      find.text('Morning'),
      t.getCenter(find.text('Gym')),
    );
    await t.pumpAndSettle();
    await shot(t, 'folder_drag');
    await g.up();
    await t.pumpAndSettle();
    expect(app.playlists.named('Morning')!.folder, 'Gym');
    await tap(find.text('Road trip'), buttons: kSecondaryButton);
    await tap(find.text('Move to folder…'));
    await shot(t, 'folder_move');
    await tap(find.widgetWithText(ListTile, 'Gym'));
    expect(app.playlists.named('Road trip')!.folder, 'Gym');

    // Within the folder.
    final top = t.getCenter(find.text('Morning')) - const Offset(0, 8);
    await (await dragFrom(t, find.text('Road trip'), top)).up();
    await t.pumpAndSettle();
    expect(
      [for (final p in app.playlists.inFolder('Gym')) p.name],
      ['Road trip', 'Morning'],
    );

    await tap(find.text('Gym'));
    expect(find.text('Morning'), findsNothing);
    expect(app.closedFolders, {'Gym'});
    await tap(find.text('Gym'));
    await tap(find.text('Gym'), buttons: kSecondaryButton);
    await tap(find.text('Rename…'));
    await t.enterText(find.byType(TextField).last, 'Sport');
    await tap(find.text('Rename'));
    expect(app.playlists.named('Morning')!.folder, 'Sport');
    await tap(find.text('Sport'), buttons: kSecondaryButton);
    await tap(find.text('Remove folder'));
    expect(app.playlists.folders, isEmpty);
    expect(entries('Morning'), ['Two.mp3', 'Three.mp3', 'Four.mp3']);
    await finish(t);
  });

  testWidgets('drags folders among the playlists', (t) async {
    await start(t);
    await addFolders(t);
    List<String> top() => [
      for (final i in app.playlists.top) PlaylistStore.keyOf(i),
    ];
    Future<void> drag(String from, String to, double dy, [String? name]) async {
      final at = t.getCenter(find.text(to)) + Offset(0, dy);
      final g = await dragFrom(t, find.text(from), at);
      await t.pumpAndSettle();
      if (name != null) await shot(t, name);
      await g.up();
      await t.pumpAndSettle();
    }

    expect(top(), ['Gym/', 'Relaxing/', 'Morning', 'Road trip']);
    await drag('Gym', 'Road trip', -8, 'folder_reorder');
    expect(top(), ['Relaxing/', 'Morning', 'Gym/', 'Road trip']);
    await shot(t, 'folder_between');
    // Not into another folder, but below it.
    await drag('Relaxing', 'Leg day', 0);
    expect(top(), ['Morning', 'Gym/', 'Relaxing/', 'Road trip']);
    expect(app.playlists.named('Leg day')!.folder, 'Gym');
    // Playlists go above a folder at its edge, else into it.
    await drag('Road trip', 'Gym', -14);
    expect(top(), ['Morning', 'Road trip', 'Gym/', 'Relaxing/']);
    await drag('Morning', 'Relaxing', 8);
    expect(app.playlists.named('Morning')!.folder, 'Relaxing');
    // The end of the list, below a folder.
    final end = t.getCenter(find.byKey(const ValueKey('end of the list')));
    await (await dragFrom(t, find.text('Leg day'), end)).up();
    await t.pumpAndSettle();
    expect(top(), ['Road trip', 'Gym/', 'Relaxing/', 'Leg day']);
    await finish(t);
  });

  testWidgets('archives and restores a playlist', (t) async {
    await start(t);
    Future<void> tap(Finder f, {int buttons = kPrimaryButton}) async {
      await t.tap(f, buttons: buttons);
      await t.pumpAndSettle();
    }

    expect(find.text('Archive'), findsNothing); // Nothing in it.
    await tap(find.text('Morning'));
    await tap(find.byTooltip('Playlist options'));
    await tap(find.text('Archive'));
    expect(app.playlists.named('Morning')!.archived, isTrue);
    expect(find.text('Morning'), findsNothing);
    await tap(find.text('Undo'));
    expect(app.playlists.named('Morning')!.archived, isFalse);

    await addFolders(t);
    await shot(t, 'folders');
    await tap(find.text('Morning'), buttons: kSecondaryButton);
    await shot(t, 'playlist_menu');
    await tap(find.text('Archive').last);
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    await tap(find.text('Archive'));
    expect(find.text('Restore'), findsNWidgets(2));
    await shot(t, 'archive');
    await tap(find.text('Summer 2019')); // It can be looked at and played.
    expect(find.text('Two'), findsOneWidget);
    await shot(t, 'archive_playlist');
    await tap(find.byTooltip('Playlist options'));
    await tap(find.text('Restore from archive'));
    expect(app.playlists.named('Summer 2019')!.place, 'Gym');
    await tap(find.text('Archive'));
    await tap(find.text('Restore'));
    expect(app.playlists.archived, isEmpty);
    expect(find.text('No playlists in the archive.'), findsOneWidget);
    await finish(t);
  });

  testWidgets('filters the playlists in the sidebar', (t) async {
    await start(t);
    await addFolders(t);
    app.setFolderOpen('Relaxing', false);
    await t.tap(find.byTooltip('Search playlists'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'cafe');
    await t.pumpAndSettle();
    expect(find.text('Café'), findsOneWidget); // Also in a closed folder.
    expect(find.text('Morning'), findsNothing);
    expect(find.text('Gym'), findsNothing);
    await t.enterText(find.byType(TextField).first, 'gym'); // A folder.
    await t.pumpAndSettle();
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.text('Café'), findsNothing);
    await shot(t, 'sidebar_search');
    await t.enterText(find.byType(TextField).first, 'xyz');
    await t.pumpAndSettle();
    expect(find.text('No playlists match your search.'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'road');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('Road trip'), findsNWidgets(2)); // It is open now.
    await t.tap(find.byType(TextField).first);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Morning'), findsOneWidget);
    expect(find.byTooltip('Search playlists'), findsOneWidget);
    await finish(t);
  });

  testWidgets('filters the playlists to add a song to', (t) async {
    await start(t);
    await addFolders(t);
    await t.tap(find.text('Two'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Add to playlist…'));
    await t.pumpAndSettle();
    await shot(t, 'add_dialog');
    Finder tile(String name) => find.widgetWithText(CheckboxListTile, name);
    expect(tile('Summer 2019'), findsNothing); // Archived.
    await t.tap(tile('Road trip'));
    await t.enterText(find.byType(TextField).last, 'caf');
    await t.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsOneWidget);
    await shot(t, 'add_dialog_search');
    await t.tap(tile('Café'));
    await t.pumpAndSettle();
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    // What was ticked before searching counts too.
    expect(entries('Road trip'), contains('Two.mp3'));
    expect(entries('Café'), contains('Two.mp3'));
    await finish(t);
  });

  testWidgets('a phone has folders, the archive and a search', (t) async {
    platform.isPhone = true;
    addTearDown(() => platform.isPhone = false);
    await start(t, size: const Size(390, 800));
    await addFolders(t);
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    await shot(t, 'phone_folders');

    // Dragged by its handle to right below the name of a folder.
    Finder handle(String name) => find.descendant(
      of: find.byKey(ValueKey(name)),
      matching: find.byIcon(Icons.drag_handle_rounded),
    );
    final g = await t.startGesture(t.getCenter(handle('Road trip')));
    await t.pump(const Duration(milliseconds: 200));
    final by =
        t.getCenter(find.text('Leg day')).dy -
        t.getCenter(find.text('Road trip')).dy;
    for (var i = 0; i < 20; i++) {
      await g.moveBy(Offset(0, (by - 10) / 20));
      await t.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(
      [for (final p in app.playlists.inFolder('Gym')) p.name],
      ['Road trip', 'Leg day', 'Warm-up'],
    );

    // A folder, to below the last playlist.
    final folder = await t.startGesture(t.getCenter(handle('folder Gym')));
    await t.pump(const Duration(milliseconds: 200));
    final down =
        t.getCenter(find.text('Morning')).dy -
        t.getCenter(find.text('Gym')).dy +
        30;
    for (var i = 0; i < 20; i++) {
      await folder.moveBy(Offset(0, down / 20));
      await t.pump(const Duration(milliseconds: 30));
    }
    await folder.up();
    await t.pumpAndSettle();
    expect(app.playlists.top.last, 'Gym');
    await shot(t, 'phone_folder_moved');

    await t.enterText(find.byType(TextField), 'warm');
    await t.pumpAndSettle();
    expect(find.text('Leg day'), findsNothing);
    await shot(t, 'phone_search');
    await t.tap(find.byTooltip('Clear search'));
    await t.pumpAndSettle();
    await t.tap(find.text('Archive'));
    await t.pumpAndSettle();
    await shot(t, 'phone_archive');
    await t.tap(find.text('Summer 2019'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect(find.text('Restore'), findsOneWidget);
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect(find.text('Leg day'), findsOneWidget);
    await finish(t);
  });

  testWidgets('holding the side of a row on a phone opens no menu', (t) async {
    platform.isPhone = true;
    addTearDown(() => platform.isPhone = false);
    await start(t, size: const Size(390, 800));
    await addFolders(t);
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    Finder handle(String name) => find.descendant(
      of: find.byKey(ValueKey(name)),
      matching: find.byIcon(Icons.drag_handle_rounded),
    );
    Future<void> holdAndDrag(Finder what, double by) async {
      final g = await t.startGesture(t.getCenter(what));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);
      for (var i = 0; i < 20; i++) {
        await g.moveBy(Offset(0, by / 20));
        await t.pump(const Duration(milliseconds: 30));
      }
      await g.up();
      await t.pumpAndSettle();
    }

    double y(String text) => t.getCenter(find.text(text)).dy;
    await holdAndDrag(handle('Road trip'), y('Morning') - y('Road trip') - 10);
    expect(
      [for (final i in app.playlists.top) PlaylistStore.keyOf(i)],
      ['Gym/', 'Relaxing/', 'Road trip', 'Morning'],
    );

    // Holding the arrow opens or closes the folder once let go.
    await t.longPress(find.byIcon(Icons.expand_less_rounded).first);
    await t.pumpAndSettle();
    expect(find.text('Remove folder'), findsNothing);
    expect(app.closedFolders, {'Gym'});

    await t.longPress(find.text('Gym')); // The name still has the menu.
    await t.pumpAndSettle();
    expect(find.text('Remove folder'), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    // The same for the songs in a playlist.
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    final handles = find.byIcon(Icons.drag_handle_rounded);
    await holdAndDrag(handles.first, y('Three') - y('Two') + 10);
    expect(entries('Morning'), ['Three.mp3', 'Two.mp3', 'Four.mp3']);
    await finish(t);
  });

  testWidgets('fits a phone', (t) async {
    platform.isPhone = true;
    addTearDown(() => platform.isPhone = false);
    await start(t, size: const Size(390, 800));
    await t.tap(find.text('Two'));
    await t.pumpAndSettle();
    await shot(t, 'phone_songs');
    await t.longPress(find.text('Two').last);
    await t.pumpAndSettle();
    expect(find.text('Add to queue'), findsOneWidget);
    expect(find.text('Select'), findsNothing); // The bar's menu, not a row's.
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.text('Two').last);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Like').last);
    await t.pumpAndSettle();
    expect(entries('Liked'), ['Two.mp3']);
    await shot(t, 'phone_player');
    await t.tapAt(const Offset(200, 40));
    await t.pumpAndSettle();
    await t.tap(find.text('Playlists'));
    await t.pumpAndSettle();
    await t.tap(find.text('Morning'));
    await t.pumpAndSettle();
    await shot(t, 'phone_playlist');
    for (final width in [384.0, 360.0]) {
      t.view.physicalSize = Size(width, 800);
      await t.pumpAndSettle();
      final hint = find.text(width < 380 ? 'Search' : 'Search playlist');
      final text = t.renderObject<RenderParagraph>(
        find.descendant(of: hint, matching: find.byType(RichText)),
      );
      // Not cut off, though the letters are wider in some test fonts.
      if (_shots != null) {
        expect(
          text.size.width,
          greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)),
        );
      }
      await shot(t, 'phone_search_field_${width.round()}');
    }
    await t.enterText(find.byType(TextField), 'Two');
    await t.pumpAndSettle();
    await shot(t, 'phone_search_field_typed');
    await t.tap(find.byTooltip('Clear search'));
    t.view.physicalSize = const Size(390, 800);
    await t.pumpAndSettle();
    await t.tap(find.text('Queue'));
    await t.pumpAndSettle();
    await shot(t, 'phone_queue');
    await t.tap(find.text('Download later'));
    await t.pumpAndSettle();
    app.later.add(['A song from the radio', 'cafe del mar bjork']);
    await t.pumpAndSettle();
    await shot(t, 'phone_later');
    await finish(t);
  });
}
