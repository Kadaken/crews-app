// The wall between the chat and the viewer must be easy to grab.
//
// Reported: "trying to grab the chat box wall to extend it in Crews is very
// difficult. it tetters." The gesture wrapped a 1px box and widened only its
// PAINTING with an OverflowBox — but Flutter hit tests a box's own bounds, not
// what its child overflows into. The band looked eleven pixels wide and
// exactly one of them answered the mouse.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a gesture does not receive taps its child overflows into', (
    tester,
  ) async {
    // The old shape, proved rather than asserted: this is why one pixel was
    // the whole target.
    var hits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => hits++,
              child: const SizedBox(
                width: 1,
                height: 200,
                child: OverflowBox(
                  maxWidth: 11,
                  child: SizedBox(width: 11, height: 200),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final centre = tester.getCenter(find.byType(GestureDetector));
    await tester.tapAt(centre);
    await tester.pump();
    expect(hits, 1, reason: 'the middle pixel always worked');

    // Four pixels away — well inside the eleven the user can SEE.
    await tester.tapAt(Offset(centre.dx + 4, centre.dy));
    await tester.pump();
    expect(
      hits,
      1,
      reason:
          'this is the fault: the visible band is not the '
          'grab area',
    );
  });

  testWidgets('a positioned overlay receives them across its whole width', (
    tester,
  ) async {
    // The new shape.
    var hits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const SizedBox.expand(),
              Positioned(
                left: 100 - 14 / 2,
                top: 0,
                bottom: 0,
                width: 14,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => hits++,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    for (final dx in const [94.0, 100.0, 106.0]) {
      await tester.tapAt(Offset(dx, 200));
      await tester.pump();
    }
    expect(hits, 3, reason: 'every pixel of the handle must answer');
  });

  test('the real handle is an overlay, not a one-pixel Row child', () {
    // Pumping the real pane needs a live bridge, so this reads the source.
    // Narrower than driving the widget, and said so rather than implied.
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf("const grabWidth = 14.0;");
    expect(start, greaterThan(0), reason: 'the grab area lost its width');
    final block = source.substring(start, start + 2200);
    expect(block.contains('Positioned('), isTrue);
    expect(block.contains('HitTestBehavior.opaque'), isTrue);
    // Measured against the screen, not the handle: the handle travels with the
    // pane it resizes, so a local coordinate resets under the pointer.
    expect(block.contains('details.globalPosition.dx'), isTrue);
    expect(block.contains('details.localPosition.dx'), isFalse);
  });
}
