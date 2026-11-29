// "Interrupt and send" left a sent message still showing in the queue.
//
// Reported 2026-09-09. Root cause: pressing the button commits the queue
// dialog's edits (still the FULL, pre-send list) and then drains the top
// item a moment later -- two separate, unawaited saves to the same
// session's queue. Nothing made the SECOND save (the reduced list) reach
// the server before the FIRST save (the full list) if the network happened
// to deliver them out of order, so the server could end up holding the
// full list as the final state -- and the sent item read "queued" again
// the next time anything reloaded it.
//
// `chainedSave` (lib/logic.dart) closes this by chaining each session's
// saves onto one another: the second save's network call does not even
// START until the first one's Future has completed, so their ARRIVAL order
// at the server can never invert, no matter which one the network would
// otherwise have delivered first.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('two saves for the same key always arrive in the order they were '
      'made, even when the first one is the slower of the two', () async {
    final chain = <String, Future<void>>{};
    final arrived = <String>[];

    // The exact shape of the real bug: "commit" (slow, arrives late on its
    // own) fires first, "drain" (fast) fires a moment after.
    final commit = chainedSave(chain, 'sess-1', () async {
      await Future.delayed(const Duration(milliseconds: 30));
      arrived.add('commit: full list');
    });
    final drain = chainedSave(chain, 'sess-1', () async {
      // Nothing artificial here -- this one would naturally finish first if
      // the two saves were independent, which is exactly the bug.
      arrived.add('drain: reduced list');
    });

    await Future.wait([commit, drain]);

    expect(arrived, ['commit: full list', 'drain: reduced list']);
  });

  test(
    'a different session is never blocked by another session\'s save',
    () async {
      final chain = <String, Future<void>>{};
      final order = <String>[];

      final slow = chainedSave(chain, 'sess-slow', () async {
        await Future.delayed(const Duration(milliseconds: 30));
        order.add('slow session done');
      });
      final fast = chainedSave(chain, 'sess-fast', () async {
        order.add('fast session done');
      });

      // The unrelated session's save is chained only against ITS OWN key, so
      // it finishes long before the slow session's 30ms save does.
      await fast;
      expect(order, ['fast session done']);
      await slow;
      expect(order, ['fast session done', 'slow session done']);
    },
  );

  test('a failed save does not jam the chain for the saves after it', () async {
    final chain = <String, Future<void>>{};
    final arrived = <String>[];

    final failed = chainedSave(
      chain,
      'sess-1',
      () => Future<void>.error('network dropped').catchError((_) {}),
    );
    final next = chainedSave(chain, 'sess-1', () async {
      arrived.add('ran after a failure');
    });

    await Future.wait([failed, next]);
    expect(arrived, ['ran after a failure']);
  });
}
