// Interrupting a turn to send something NOW, past the queue.
//
// Reported 2026-09-08: "interrupt and send now button in the queue isn't quite
// working. Also if there is a message here, the red stop button with the white
// square, that white square should become a white arrow which is the way to
// send and interrupt OUTSIDE the queue."
//
// Two separate failures. The queue's button stopped the running turn and then
// sent nothing at all whenever the queue was HELD -- the drain it called
// returned in silence at the hold check. And the composer had no way to reach
// a running turn with a new message at all: the blue arrow queues, and the red
// button only ever halted.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The real body of `_fireQueuedPromptNowFor()`, from its declaration up to
/// the next method, `_waitUntilSessionIdle()` -- the actual method
/// boundary, never a magic character count. BUILD 57 added a keyed Relay
/// outcome branch near the start of this same method; a fixed-length
/// slice picked before that addition existed silently stopped covering
/// the unchanged ordinary-item branch further down. This grows with the
/// method itself, so a future honest addition inside it can never
/// truncate the oracle again the same way.
String _fireQueuedPromptNowForBody(String source) {
  final start = source.indexOf('Future<void> _fireQueuedPromptNowFor(');
  final end = source.indexOf('Future<void> _waitUntilSessionIdle(', start);
  return start >= 0 && end > start ? source.substring(start, end) : '';
}

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  group('the queue button sends when it is pressed', () {
    test('an explicit press is not swallowed by the hold', () {
      expect(main.contains('void _drainQueue({bool byHand = false})'), isTrue);
      expect(
        main.contains(
          '!byHand && sessionId != null && _queueHeld.contains(sessionId)',
        ),
        isTrue,
      );
    });

    test('the button asks for the by-hand drain', () {
      // 2026-09-10: the logic moved into a session-explicit twin so Relay's
      // two independent queue buttons (one per side) could each target
      // their own session instead of whichever was _activeSessionId --
      // _fireQueuedPromptNow() itself is now a thin delegating wrapper.
      final body = _fireQueuedPromptNowForBody(main);
      expect(body, isNotEmpty);
      expect(body.contains('_drainQueueFor(sessionId, byHand: true)'), isTrue);
    });

    test('the automatic drains still respect the hold', () {
      // Bypassing the hold is for a press only. The two self-firing paths --
      // a turn ending, and a queue draining itself -- must still stop dead.
      // 2026-09-10: _drainQueue and _drainQueueForSession both delegate to
      // one consolidated _drainQueueFor now (Relay needed a session-explicit
      // drain too, and the two were re-implementing the same hold check).
      expect(main.contains('void _drainQueue({bool byHand = false})'), isTrue);
      final auto = main.indexOf('void _drainQueueFor(String? sessionId');
      expect(auto, greaterThan(0));
      expect(
        main
            .substring(auto, auto + 400)
            .contains('_queueHeld.contains(sessionId)) return;'),
        isTrue,
      );
    });

    test('a press that sends nothing says so', () {
      final body = _fireQueuedPromptNowForBody(main);
      expect(body, isNotEmpty);
      expect(body.contains('_queueFor(sessionId).length == waiting'), isTrue);
      expect(body.contains('That did not send'), isTrue);
      // And when it DID send while held, the rest stay put and it says that.
      expect(body.contains('The queue is still held'), isTrue);
    });
  });

  group('the red button sends outside the queue', () {
    test('the square becomes an arrow once there is something to send', () {
      final start = main.indexOf("key: const ValueKey('composer-stop')");
      expect(start, greaterThan(0));
      final block = main.substring(start - 2000, start + 2600);
      // Rebuilt on every keystroke -- the composer itself does not rebuild
      // while typing, so without this the glyph would never change.
      expect(
        block.contains('ValueListenableBuilder<TextEditingValue>'),
        isTrue,
      );
      expect(block.contains('hasMessage'), isTrue);
      // Line breaks are the formatter's business, so match across them.
      expect(
        RegExp(
          r'hasMessage\s*\?\s*Icons\.arrow_upward\s*:\s*Icons\.square',
        ).hasMatch(block),
        isTrue,
      );
    });

    test('the arrow interrupts and sends; the square only halts', () {
      final start = main.indexOf("key: const ValueKey('composer-stop')");
      final block = main.substring(start, start + 1200);
      expect(
        RegExp(
          r'hasMessage\s*\?\s*onInterruptAndSend\s*:\s*onStop',
        ).hasMatch(block),
        isTrue,
      );
    });

    test('it waits for the turn to actually stop before sending', () {
      // Sending into a still-running turn silently re-queues, which is the
      // exact behaviour this button exists to avoid.
      final start = main.indexOf('Future<void> _interruptAndSendComposer()');
      expect(start, greaterThan(0));
      final body = main.substring(start, start + 1400);
      expect(body.contains('await _stopActiveTurn()'), isTrue);
      expect(body.contains('await _waitUntilSessionIdle(sessionId)'), isTrue);
      expect(
        body.indexOf('_waitUntilSessionIdle') < body.indexOf('_sendPrompt()'),
        isTrue,
      );
    });

    test('a turn that will not stop keeps the text and says so', () {
      final start = main.indexOf('Future<void> _interruptAndSendComposer()');
      final body = main.substring(start, start + 1400);
      expect(body.contains('still in the box'), isTrue);
    });

    test('the blue arrow still queues', () {
      expect(main.contains("? 'Queue this message'"), isTrue);
    });
  });
}
