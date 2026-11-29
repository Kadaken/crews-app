// BUILD 33 (Section M) — the Options -> Agents client-safety notice.
//
// Drives the real production ClientSafetyNotice widget (the one actually
// placed in the Options -> Agents "Client safety" card, next to the Codex
// sandbox card) rendered inside a MaterialApp -- never a source-string
// assertion against main.dart, never a test-only route.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'renders the real notice text with the correct plain-words claims',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ClientSafetyNotice())),
      );

      final text = tester.widget<Text>(
        find.byKey(const ValueKey('crews-client-safety-notice')),
      );
      final data = text.data ?? '';

      expect(data, isNotEmpty);
      expect(data, contains('Claude asks before deleting'));
      expect(data, contains('Codex does not ask'));
      expect(data, contains('Workspace-write'));
      expect(data, contains('Full access'));
      expect(data, contains('Gemini follows its own approval policy'));
      expect(data, contains('Ollama'));
      expect(data, contains('cannot delete files or run shell commands'));
    },
  );

  testWidgets('never claims every assistant asks before deleting', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ClientSafetyNotice())),
    );

    final data =
        tester
            .widget<Text>(
              find.byKey(const ValueKey('crews-client-safety-notice')),
            )
            .data ??
        '';

    // The one absolute claim allowed is that Codex specifically does not
    // ask -- never a blanket "assistants ask" or "every client asks".
    expect(data, isNot(contains('every assistant')));
    expect(data, isNot(contains('every client')));
    expect(data, isNot(contains('All assistants')));
    expect(data, isNot(contains('All clients')));
  });

  testWidgets(
    'never implies sandboxing makes a deletion recoverable, and never uses the word at all',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ClientSafetyNotice())),
      );

      final data =
          tester
              .widget<Text>(
                find.byKey(const ValueKey('crews-client-safety-notice')),
              )
              .data ??
          '';

      expect(data.toLowerCase(), isNot(contains('recoverable')));
      expect(data.toLowerCase(), isNot(contains('recover')));
      expect(data.toLowerCase(), isNot(contains('undo')));
      expect(data.toLowerCase(), isNot(contains('safe to delete')));
    },
  );

  testWidgets(
    'the Codex sandbox distinction is stated: workspace-write contains, full access does not',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ClientSafetyNotice())),
      );

      final data =
          tester
              .widget<Text>(
                find.byKey(const ValueKey('crews-client-safety-notice')),
              )
              .data ??
          '';

      final workspaceWriteIndex = data.indexOf('Workspace-write');
      final fullAccessIndex = data.indexOf('Full access');
      expect(workspaceWriteIndex, greaterThanOrEqualTo(0));
      expect(fullAccessIndex, greaterThan(workspaceWriteIndex));
      expect(data, contains('does not'));
    },
  );
}
