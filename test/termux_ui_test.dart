import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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
import 'package:music_player/platform.dart' as platform;
import 'package:music_player/player.dart';
import 'package:music_player/termux.dart';

import 'fake_youtube.dart';

class _Engine extends Fake implements AudioEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Meter extends LoudnessMeter {
  @override
  Future<LoudnessReading?> measure(String file) async => null;
}

/// Set to a folder to save pictures of the screens there.
final _shots = Platform.environment['SCREENSHOTS'];

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('music_player/termux');
  var access = 'notInstalled';

  /// What the check prints, and how it ends.
  var check = ('', 0);

  // The font that tests have otherwise is too wide for a phone.
  setUpAll(() async {
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
        '/material_fonts';
    Future<void> load(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        final bytes = File('$fonts/$f').readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }

    await load('Roboto', [
      'Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', //
    ]);
    await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });

  setUp(() {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'access') return access;
      if (call.method == 'run') {
        final args = call.arguments as Map, list = args['args'] as List;
        final files = list[3] as String;
        File('$files.out').writeAsStringSync(check.$1);
        File('$files.pid').createSync();
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('finished', {
              'id': args['id'], 'code': check.$2, 'problem': null, //
            }),
          ),
          (_) {},
        );
      }
      return null;
    });
  });

  Future<void> shot(WidgetTester t, String name) async {
    if (_shots == null) return;
    await t.runAsync(() async {
      final b = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final image = await b.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> settle(WidgetTester t, String text) async {
    for (var i = 0; i < 100 && find.text(text).evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(find.text(text), findsOneWidget);
    await t.pump(const Duration(milliseconds: 500));
  }

  testWidgets('sets Termux up on a phone, and then searches and imports', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    platform.isPhone = platform.canImport = true;
    final couldImport = Platform.isWindows || Platform.isMacOS;
    addTearDown(() {
      platform.isPhone = false;
      platform.canImport = couldImport;
    });
    t.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final dir = Directory.systemTemp.createTempSync('ui');
    final root = dir.path.replaceAll('\\', '/');
    File('test/fixtures/v24.mp3').copySync('$root/One.mp3');
    final library = Library('$root/.data')..open(root);
    await t.runAsync(library.refresh);
    final app = AppModel(
      library,
      PlaylistStore()..open(root),
      PlayerController(_Engine(), library, '$root/.data'),
      Loudness(_Meter(), '$root/.data'),
      '$root/.data',
    )..useTermux(Termux(root));
    app.later.open(root);
    await t.pumpWidget(RepaintBoundary(child: MusicApp(app: app)));
    await t.pumpAndSettle();
    await shot(t, 'phone_home');

    Future<void> comeBack() async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
    }

    await t.tap(find.byTooltip('Search for a song to import'));
    await t.pumpAndSettle();
    expect(find.text('Get Termux'), findsOneWidget);
    expect(find.text('Open Termux'), findsNothing);
    await shot(t, 'phone_setup_1');

    access = 'notAllowed';
    await comeBack();
    await settle(t, 'Allow');
    expect(find.text('Get Termux'), findsNothing);

    access = 'allowed';
    check = ('yt-dlp\ndeno\n', 1);
    await comeBack();
    await settle(t, 'Not installed in Termux yet: yt-dlp, deno.');
    expect(app.termuxReady, isFalse);
    await shot(t, 'phone_setup_2');

    check = ('2027.01.01\n', 0);
    await t.tap(find.text('Check'));
    await t.pump();
    await settle(t, 'All set, with yt-dlp 2027.01.01.');
    expect(app.termuxReady, isTrue);
    await shot(t, 'phone_setup_3');

    // Goes on with what the user wanted, with the keyboard open.
    app.importer.startProcess = fakeYoutube;
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    await shot(t, 'phone_search_keyboard');
    await t.enterText(find.byType(TextField).last, 'cafe del mar');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await settle(t, 'Café del Mar (Official Video)');
    t.view.viewInsets = FakeViewPadding.zero;
    await t.pumpAndSettle();
    await shot(t, 'phone_search');
    await t.tap(find.text('Import').first);
    await t.pump();
    await settle(t, '4:11 · In your library · Björk');
    await shot(t, 'phone_imported');
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();

    // It isn't asked again.
    await t.tap(find.byTooltip('Import from YouTube or Spotify'));
    await t.pumpAndSettle();
    expect(find.text('Links to videos, songs or playlists'), findsOneWidget);
    await shot(t, 'phone_import');
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    app.playlists.dispose();
    app.later.dispose();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    dir.deleteSync(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });
}
