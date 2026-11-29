import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'an implausible saved key shows the exact approved warning sentence',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: KeyStatusLine(looksLikeKey: false)),
        ),
      );
      await tester.pump();

      expect(find.text(KeyStatusLine.implausibleWarning), findsOneWidget);
      expect(find.text('Stored locally'), findsNothing);
    },
  );

  testWidgets('a credible saved key shows Stored locally and no warning', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: KeyStatusLine(looksLikeKey: true)),
      ),
    );
    await tester.pump();

    expect(find.text('Stored locally'), findsOneWidget);
    expect(find.text(KeyStatusLine.implausibleWarning), findsNothing);
  });

  test('KeyEntry.fromJson maps the backend looks_like_key boolean', () {
    final implausible = KeyEntry.fromJson(const {
      'service': 'Other',
      'name': 'TEST_KEY',
      'value': 'cat',
      'looks_like_key': false,
    });
    expect(implausible.looksLikeKey, isFalse);

    final credible = KeyEntry.fromJson(const {
      'service': 'Other',
      'name': 'TEST_KEY',
      'value': 'a-genuinely-long-credential-value',
      'looks_like_key': true,
    });
    expect(credible.looksLikeKey, isTrue);
  });

  test('KeyEntry.fromJson defaults to credible for an older payload', () {
    final legacy = KeyEntry.fromJson(const {
      'service': 'Other',
      'name': 'TEST_KEY',
      'value': 'a-genuinely-long-credential-value',
    });
    expect(legacy.looksLikeKey, isTrue);
  });
}
