import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _mount(WidgetTester tester, double width, double scale) async {
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 214,
              child: Align(
                alignment: Alignment.topLeft,
                child: UnansweredBanner(
                  text:
                      'Please continue the audit of the relay transport '
                      'and report every failing case with its exact output.',
                  onSendAgain: () {},
                  onDiscard: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final scale in [1.0, 1.4]) {
    testWidgets('banner fits at the real 158px inner width, scale $scale', (
      tester,
    ) async {
      await _mount(tester, 158 + 18, scale);
      expect(tester.takeException(), isNull);
      expect(find.text('Send again'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
      expect(find.textContaining('never got a reply'), findsOneWidget);
      final banner = tester.getSize(find.byType(UnansweredBanner));
      expect(banner.height, lessThan(214));
    });
  }

  testWidgets('wide presentation keeps actions on one row', (tester) async {
    await _mount(tester, 600, 1.0);
    expect(tester.takeException(), isNull);
    final send = tester.getTopLeft(find.text('Send again')).dy;
    final head = tester.getTopLeft(find.textContaining('never got')).dy;
    expect((send - head).abs(), lessThan(12));
  });
}
