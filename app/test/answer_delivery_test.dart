// Where an answer goes when a question is answered after the turn ended.
//
// Reported: "I pressed the type something else button and typed in the window
// and it went into the queue instead of sending." The turn had finished --
// the bubble said Done -- so there was nothing to queue behind.
//
// The cause: the check for "is a turn running" scanned the visible messages
// for a 'running' status. One stale message left in that state from an earlier
// turn answered yes forever.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('it no longer decides by scanning message statuses', () {
    expect(
      source.contains(
        "for (final message in _messages) {\n"
        "      if (message.status == 'running') return true;",
      ),
      isFalse,
      reason: 'a stale running message poisons this check',
    );
  });

  test('it asks the same thing the composer asks', () {
    expect(
      source.contains(
        'bool _sessionIsRunning(String sessionId) => _isSessionBusy(sessionId);',
      ),
      isTrue,
    );
  });

  test('an answer to a finished turn is SENT, not queued', () {
    // The order in _answerLiveQuestion: try the live turn, then -- if nothing
    // is running -- send it as an ordinary message. Queueing is last.
    final start = source.indexOf('Future<void> _answerLiveQuestion');
    expect(start, greaterThan(0));
    final block = source.substring(start, start + 1600);
    expect(
      block.indexOf('_sendPromptToSession'),
      lessThan(block.indexOf('_enqueuePrompt')),
      reason: 'queueing must be the fallback, not the first choice',
    );
  });
}
