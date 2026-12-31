import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music_player/ui/theme.dart';

void main() {
  for (final accent in Accent.values) {
    testWidgets('the knob of a ${accent.name} switch shows under the mouse', (
      t,
    ) async {
      // As on a computer; a phone doesn't show what the mouse is over.
      final focus = FocusManager.instance;
      focus.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => focus.highlightStrategy = FocusHighlightStrategy.automatic,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(accent),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                child: SizedBox(
                  width: 300,
                  child: SwitchListTile(
                    title: const Text('On'),
                    value: true,
                    onChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final knob = t.getCenter(find.byType(Switch)) + const Offset(10, 0);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);

      Future<void> look(String when) async {
        await t.pumpAndSettle();
        final box = t.renderObject<RenderRepaintBoundary>(
          find
              .ancestor(
                of: find.byType(SwitchListTile),
                matching: find.byType(RepaintBoundary),
              )
              .first,
        );
        final at = box.globalToLocal(knob);
        late Color seen;
        await t.runAsync(() async {
          final image = await box.toImage();
          if (Platform.environment['SCREENSHOTS'] case final folder?) {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$folder/switch_${accent.name}_$when.png')
                .writeAsBytesSync(png!.buffer.asUint8List());
          }
          final data = (await image.toByteData())!;
          final i = (at.dy.round() * image.width + at.dx.round()) * 4;
          seen = Color.fromARGB(
            255,
            data.getUint8(i),
            data.getUint8(i + 1),
            data.getUint8(i + 2),
          );
        });
        expect(seen, isSameColorAs(accent.onColor), reason: when);
      }

      await look('normal');
      await mouse.moveTo(knob);
      await look('hovered');
      await mouse.down(knob);
      await look('pressed');
      await mouse.up();
    });
  }
}
