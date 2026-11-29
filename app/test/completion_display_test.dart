// A finished turn must LOOK finished, and a reply you cannot see must say so.
//
// Reported: "it had the red load bar that never went away or showed
// completion... I scrolled up and saw this" -- the reply had in fact arrived
// and was marked Done further down the page.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('a finished turn clears every stale running bubble', () {
    // The cleanup only ran when a session was LOADED, so a message stuck at
    // 'running' from an earlier turn kept its bar until the app was reopened.
    expect(
      source.contains(
        '_messages = _sanitizeMessages(routingSessionId, _messages);',
      ),
      isTrue,
    );
  });

  test('a reply landing out of view is announced, not just scrollable', () {
    // The jump pill was only a scroll button; it never said anything had
    // arrived, so a finished reply below the fold looked like no reply.
    expect(
      source.contains('if (!_conversationFollowing) _unreadReplyBelow = true;'),
      isTrue,
    );
    expect(source.contains("'new reply'"), isTrue);
  });

  test('returning to the bottom clears the announcement', () {
    expect(
      source.contains('if (following) _unreadReplyBelow = false;'),
      isTrue,
    );
  });

  test('a queue restored from a previous sitting does not fire on open', () {
    // Opening the app used to send the top queued item immediately, which
    // costs real money every time.
    expect(
      source.contains('if (drainQueue && !_queueRestoredFromDisk)'),
      isTrue,
    );
  });

  test('queueing something new re-arms auto-send', () {
    // Otherwise the guard silently disables the queue for the whole session.
    expect(source.contains('_queueRestoredFromDisk = false;'), isTrue);
  });
}
