// A queued message can be held instead of firing the moment a turn ends.
//
// Asked for during a long build: "the one I have in the chamber now is the
// next steps, but I'm not even sure what its current response will be when it
// finishes." A reply that changes the plan should not be answered by a message
// written before it existed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();
  final bridge = File('lib/bridge.dart').readAsStringSync();

  test('both drain paths respect the hold', () {
    // Missing either one means the queue fires anyway from the other.
    expect(main.contains('_queueHeld.contains(sessionId)'), isTrue);
    expect(
      RegExp(r'_queueHeld\.contains\(sessionId\)').allMatches(main).length,
      greaterThanOrEqualTo(2),
    );
  });

  test('the hold is per session, not global', () {
    // One long build must not stop a different project's queue.
    expect(main.contains('final _queueHeld = <String>{};'), isTrue);
  });

  test('it survives a restart', () {
    // Holding a message and then reopening the app must not fire it -- that is
    // the exact moment the hold matters most.
    expect(main.contains('heldQueueSessionIds: _queueHeld.toList()'), isTrue);
    expect(bridge.contains("json['queue_held'] = true;"), isTrue);
    expect(main.contains("queueHeld: json['queue_held'] == true,"), isTrue);
    expect(main.contains('_queueHeld.add(session.id)'), isTrue);
  });

  test('releasing sends straight away rather than waiting for a turn', () {
    // 2026-09-10: this queue dialog is now session-explicit (Relay's two
    // independent queue buttons each need to open their own, not whichever
    // chat happened to be _activeSessionId) -- releasing now calls the
    // consolidated drain directly for THIS session, not the active-only
    // `_drainQueue()` shortcut.
    final start = main.indexOf('onHeldChanged: (hold)');
    expect(start, greaterThan(0));
    expect(
      main.substring(start, start + 800).contains('_drainQueueFor(sessionId)'),
      isTrue,
    );
  });

  test('the control says what happens, not what mode it is in', () {
    expect(main.contains("'Sends when this turn ends'"), isTrue);
    expect(main.contains("'Holding'"), isTrue);
  });
}
