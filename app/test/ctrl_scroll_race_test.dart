// Reported 2026-09-09: "ctrl + scroll should zoom on the spot and NOT
// trigger the scroll bar, however it scrolls up or down while zooming
// marginally." The existing "ctrl wheel zoom" test pumps a frame between
// pressing Ctrl and sending the wheel event, which gives the widget's
// setState-driven IgnorePointer time to take effect first -- that is NOT the
// real gesture. Pressing Ctrl and immediately scrolling, the way anyone
// actually does it, can deliver the wheel event before that frame lands, so
// the IgnorePointer guard is still reading its stale (not-yet-ignoring)
// value and the underlying ListView receives the wheel event too.
import 'package:flutter/gestures.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'ctrl+wheel zooms without leaking a scroll when the wheel arrives '
    'before the key-press has been rebuilt',
    (tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var scale = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ScopedTextZoom(
                scale: scale,
                onAdjust: (delta) => setState(() => scale += delta / 100),
                child: ListView.builder(
                  controller: controller,
                  itemCount: 100,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 40, child: Text('Message $index')),
                ),
              ),
            ),
          ),
        ),
      );
      controller.jumpTo(600);
      await tester.pump();
      final before = controller.offset;

      // Ctrl goes down and the wheel moves in the SAME gesture, with no
      // frame in between -- this is the part the old test skipped.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(ScopedTextZoom)),
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(scale, closeTo(1.02, 0.001));
      expect(
        controller.offset,
        before,
        reason: 'the wheel scrolled the list even though Ctrl was held',
      );
    },
  );
}
