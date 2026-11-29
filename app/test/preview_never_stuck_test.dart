// A viewer pane never sits on "Loading…" forever.
//
// Reported with four panes stuck for seventeen minutes: "I'm not sure why they
// have been on loading for so long. My first intuition tells me Crews has
// frozen." It had not — the agent was working the whole time. The panes had
// failed to read their files and the failure was swallowed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('a failed preview fetch is no longer swallowed', () {
    expect(
      source.contains(
        '} catch (_) {\n      // Panel just keeps its previous content.',
      ),
      isFalse,
    );
    expect(source.contains("error: 'Could not read this file:"), isTrue);
  });

  test('the pane shows that error instead of Loading', () {
    expect(source.contains('? preview!.error'), isTrue);
  });

  test('a pane that already has content keeps it', () {
    // Replacing real content with an error message would be worse than the
    // stale content.
    expect(
      source.contains(
        "if (_panelPreviews[path]?.content.isNotEmpty ?? false) return;",
      ),
      isTrue,
    );
  });

  test('the error is trimmed to one line', () {
    // A pane has room for one line, not a stack trace.
    expect(source.contains('static String clean(Object error)'), isTrue);
    expect(source.contains('text.length > 90'), isTrue);
  });

  test('a pane whose file does not exist is removed, not left as an error', () {
    // The agent touched something that no longer exists -- a temporary file, a
    // redirect target, a name that was never a file. Asked: "why is it
    // listed?" A pane reading "file not found" forever is worse than no pane.
    expect(source.contains("text.contains('file not fou')"), isTrue);
    final start = source.indexOf("text.contains('file not fou')");
    final block = source.substring(start, start + 600);
    expect(block.contains('_agentPanelPaths = _agentPanelPaths'), isTrue);
  });

  test('a preview that came back empty says why, not Loading', () {
    // The bridge can answer ok with no content at all -- a file it does not
    // read as text, or an empty one. That is an ANSWER, so nothing else is
    // coming; "Loading…" there was a lie the pane told forever. Reported with
    // four .dart panes stuck at once.
    expect(source.contains(": preview == null"), isTrue);
    final start = source.indexOf(": preview == null");
    final block = source.substring(start, start + 300);
    expect(block.contains("'Loading…'"), isTrue);
    expect(block.contains("'This file is empty'"), isTrue);
    expect(block.contains("'Not a text file'"), isTrue);
  });

  test('only a pane with no answer yet is still loading', () {
    // "Loading…" must be reachable ONLY through preview == null.
    final loading = "'Loading…'".allMatches(source).length;
    expect(loading, 1);
  });
}
