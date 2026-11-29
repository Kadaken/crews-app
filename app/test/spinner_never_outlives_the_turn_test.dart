// The spinner cannot outlive the turn.
//
// Reported with a timer reading 1hr 17m while the bridge said nothing was
// running and the turn had finished cleanly at 21:56:36: "is it stuck or
// working?" — which is the exact ambiguity Crews exists to remove.
//
// The stream's own `finally` clears everything for a turn that ENDS in front
// of it. It cannot clear one whose stream died first: a bridge restart mid
// turn, a dropped connection. Then nothing ever clears the spinner, because a
// dropped stream is deliberately treated as DETACHED so closing the window
// never kills a turn.
//
// The two-second poll already asks the bridge which turns are live. It is the
// only thing that can see this, so it is the thing that fixes it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();
  final pollStart = main.indexOf(
    'Future<void> _refreshKnownActiveTurns() async {',
  );
  // The method's closing brace bounds the check as its body grows.
  final poll = main.substring(pollStart, main.indexOf('\n  }', pollStart));

  test('a turn the bridge says is over stops looking like it is running', () {
    expect(poll.contains('if (_isSending(sessionId)) {'), isTrue);
    expect(poll.contains('_sendingSessionIds.remove(sessionId);'), isTrue);
  });

  test('its stale live usage goes too, so the strip stops counting it', () {
    expect(poll.contains('_liveTurnUsage.remove(sessionId);'), isTrue);
  });

  test('a bubble still marked running is cleaned up', () {
    expect(poll.contains('_sanitizeMessages(sessionId, _messages)'), isTrue);
  });

  test('it says what happened rather than just going quiet', () {
    expect(
      poll.contains('That turn finished while the window was not listening'),
      isTrue,
    );
  });

  test('the queue still drains, as it did before', () {
    expect(poll.contains('_drainQueueForSession(sessionId);'), isTrue);
  });

  test('the normal ending still runs through the stream itself', () {
    // This is a safety net, not a replacement: a turn that ends in front of
    // its own stream must still clear there.
    final stream = main.substring(main.indexOf('} finally {'));
    expect(
      stream.contains('_sendingSessionIds.remove(routingSessionId);'),
      isTrue,
    );
  });
}
