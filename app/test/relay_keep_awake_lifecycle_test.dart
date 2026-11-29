// BUILD 54: the fake-inhibitor oracle for RelayKeepAwakeController. No
// platform process, no real systemd-inhibit -- every behavior proven by
// value/effect against the injected RelayKeepAwakeInhibitor contract.
import 'dart:async';

import 'package:crews_app/main.dart' show RelayAutopilotStopReason;
import 'package:crews_app/relay_keep_awake.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeKeepAwakeLease implements RelayKeepAwakeLease {
  FakeKeepAwakeLease(this._onReleased);
  final void Function(FakeKeepAwakeLease lease) _onReleased;
  final _endedCompleter = Completer<void>();
  bool released = false;
  int releaseCallCount = 0;

  /// Test-only: when set, release() still performs its own bookkeeping
  /// (marks released, notifies the inhibitor, completes [ended]) and THEN
  /// throws this -- simulating a real platform release that reports
  /// failure after genuinely attempting the close.
  Object? throwOnRelease;

  @override
  Future<void> get ended => _endedCompleter.future;

  @override
  Future<void> release() async {
    releaseCallCount++;
    if (released) return;
    released = true;
    _onReleased(this);
    if (!_endedCompleter.isCompleted) _endedCompleter.complete();
    if (throwOnRelease != null) {
      final error = throwOnRelease!;
      throwOnRelease = null;
      throw error;
    }
  }

  /// Test-only: simulate the underlying process/handle ending on its own,
  /// without release() ever being called.
  void simulateUnexpectedExit() {
    if (released) return;
    released = true;
    _onReleased(this);
    if (!_endedCompleter.isCompleted) _endedCompleter.complete();
  }
}

/// Records every acquire call and tracks live leases so a leaked handle
/// is a checkable, failing fact -- never assumed clean.
class FakeKeepAwakeInhibitor implements RelayKeepAwakeInhibitor {
  final List<FakeKeepAwakeLease> liveLeases = [];
  // Every lease ever created, including already-released ones -- so a
  // test can still inspect a released lease's own releaseCallCount after
  // it has left [liveLeases].
  final List<FakeKeepAwakeLease> allLeases = [];
  final List<String> acquireReasons = [];
  var acquireCount = 0;
  bool nextAcquireUnavailable = false;
  Object? nextAcquireThrows;

  /// Test-only: when set, acquire() awaits this before resolving --
  /// lets a test hold an acquire "in flight" and control exactly when it
  /// finishes, to simulate a stop/close/error/dispose signal arriving
  /// WHILE acquisition is still pending (the Architect-return race).
  Completer<void>? pendingGate;

  @override
  Future<RelayKeepAwakeAcquireResult> acquire({required String reason}) async {
    acquireCount++;
    acquireReasons.add(reason);
    final gate = pendingGate;
    if (gate != null) await gate.future;
    if (nextAcquireThrows != null) {
      final error = nextAcquireThrows!;
      nextAcquireThrows = null;
      throw error;
    }
    if (nextAcquireUnavailable) {
      nextAcquireUnavailable = false;
      return const RelayKeepAwakeUnavailable('fake: unavailable');
    }
    final lease = FakeKeepAwakeLease(liveLeases.remove);
    liveLeases.add(lease);
    allLeases.add(lease);
    return RelayKeepAwakeAcquired(lease);
  }
}

/// BUILD 54 final correction (Architect return, 2026-09-17): the ONE
/// shared leak verifier every lifecycle/race test in this file passes
/// through -- so the leak check is never an ad hoc `isEmpty` a test could
/// forget or word slightly differently, and `test: the leak verifier
/// itself` (below) proves it genuinely fails on a real leak rather than
/// merely being satisfiable by an already-clean fake.
void verifyNoLiveLeases(FakeKeepAwakeInhibitor fake) {
  if (fake.liveLeases.isNotEmpty) {
    fail(
      'leak detected: ${fake.liveLeases.length} live lease(s) still held '
      'at verification time',
    );
  }
}

void main() {
  test('1. entering running acquires exactly one lease', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);

    await controller.onRunning();

    expect(fake.acquireCount, 1);
    expect(fake.liveLeases, hasLength(1));
    expect(controller.state, RelayKeepAwakeState.active);
    await controller.dispose();
    verifyNoLiveLeases(fake);
  });

  test('2. repeating running/reconcile does not acquire twice', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);

    await controller.onRunning();
    await controller.onRunning();
    await controller.onRunning();

    expect(fake.acquireCount, 1);
    expect(fake.liveLeases, hasLength(1));
    await controller.dispose();
    verifyNoLiveLeases(fake);
  });

  test('2b. two concurrent running notifications (racing before the first '
      'acquire resolves) still acquire exactly once', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);

    await Future.wait([controller.onRunning(), controller.onRunning()]);

    expect(fake.acquireCount, 1);
    expect(fake.liveLeases, hasLength(1));
    await controller.dispose();
    verifyNoLiveLeases(fake);
  });

  test('3. Pause releases it', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();

    await controller.onAutopilotStopped(RelayAutopilotStopReason.paused);

    verifyNoLiveLeases(fake);
    expect(controller.state, RelayKeepAwakeState.idle);
  });

  // 4. each automatic BUILD 51 stop reason releases it, one row per reason.
  for (final reason in RelayAutopilotStopReason.values) {
    test('4. stop reason $reason releases the lease', () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();
      expect(fake.liveLeases, hasLength(1), reason: 'setup: lease acquired');

      await controller.onAutopilotStopped(reason);

      verifyNoLiveLeases(fake);
      expect(controller.state, RelayKeepAwakeState.idle);
    });
  }

  test('5. Relay close releases it', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();

    await controller.onRelayClosed();

    verifyNoLiveLeases(fake);
    expect(controller.state, RelayKeepAwakeState.idle);
  });

  test('6. controller error releases it', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();

    await controller.onControllerError();

    verifyNoLiveLeases(fake);
    expect(controller.state, RelayKeepAwakeState.idle);
  });

  test('7. dispose/app-shutdown cleanup releases it', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();

    await controller.dispose();

    verifyNoLiveLeases(fake);
    expect(controller.state, RelayKeepAwakeState.idle);
  });

  test(
    '8. release remains exactly once if several cleanup signals race or repeat',
    () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();
      final lease = fake.liveLeases.single;

      await Future.wait([
        controller.onAutopilotStopped(RelayAutopilotStopReason.turnError),
        controller.onRelayClosed(),
        controller.onControllerError(),
        controller.dispose(),
      ]);
      // A repeat after they've all already completed, too.
      await controller.dispose();
      await controller.onRelayClosed();

      verifyNoLiveLeases(fake);
      expect(
        lease.releaseCallCount,
        1,
        reason:
            'the underlying lease.release() must be called exactly once, '
            'even though six cleanup signals fired',
      );
    },
  );

  test('9. Continue after a completed release acquires one new lease, while '
      'Continue during the existing run does not', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();
    expect(fake.acquireCount, 1);

    // Continue while already running -- no second lease.
    await controller.onRunning();
    expect(fake.acquireCount, 1);
    expect(fake.liveLeases, hasLength(1));

    await controller.onAutopilotStopped(RelayAutopilotStopReason.complete);
    verifyNoLiveLeases(fake);

    // Continue after a completed release -- a genuine new lease.
    await controller.onRunning();
    expect(fake.acquireCount, 2);
    expect(fake.liveLeases, hasLength(1));

    await controller.dispose();
    verifyNoLiveLeases(fake);
  });

  test(
    '10a. an unavailable acquire result leaves zero live handles and never throws',
    () async {
      final fake = FakeKeepAwakeInhibitor()..nextAcquireUnavailable = true;
      final controller = RelayKeepAwakeController(inhibitor: fake);

      await controller.onRunning();

      verifyNoLiveLeases(fake);
      expect(controller.state, RelayKeepAwakeState.unavailable);
    },
  );

  test(
    '10b. an acquire exception leaves zero live handles and never throws into the caller',
    () async {
      final fake = FakeKeepAwakeInhibitor()
        ..nextAcquireThrows = StateError('simulated launch failure');
      final controller = RelayKeepAwakeController(inhibitor: fake);

      await controller.onRunning(); // must not throw

      verifyNoLiveLeases(fake);
      expect(controller.state, RelayKeepAwakeState.unavailable);
    },
  );

  test(
    '11. an unexpected lease exit clears owned state, reported truthfully as '
    'unavailable (not idle), without polling or automatic reacquire',
    () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();
      final lease = fake.liveLeases.single;

      lease.simulateUnexpectedExit();
      // Let the controller's `lease.ended` listener run.
      await Future<void>.delayed(Duration.zero);

      // BUILD 54 final correction (Architect return, 2026-09-17): a run
      // that is still active but has just lost its inhibitor is
      // truthfully `unavailable`, not `idle` -- the run's one attempt is
      // spent and Crews is no longer holding the computer awake.
      expect(controller.state, RelayKeepAwakeState.unavailable);
      expect(fake.acquireCount, 1, reason: 'no automatic reacquire');

      // BUILD 54 Architect return, finding 2: ordinary running
      // reconciliation for the SAME run must not retry after an
      // unexpected exit either -- see the dedicated
      // "one attempt per run" group below for the full stop+Continue
      // proof.
      await controller.onRunning();
      expect(
        fake.acquireCount,
        1,
        reason:
            'ordinary reconcile must not auto-reacquire within the '
            'same run',
      );
      await controller.dispose();
      verifyNoLiveLeases(fake);
    },
  );

  test('11b. a stale unexpected-exit signal from a SUPERSEDED lease does not '
      'clear the current lease', () async {
    final fake = FakeKeepAwakeInhibitor();
    final controller = RelayKeepAwakeController(inhibitor: fake);
    await controller.onRunning();
    final firstLease = fake.liveLeases.single;
    await controller.onAutopilotStopped(RelayAutopilotStopReason.complete);
    await controller.onRunning();
    expect(fake.liveLeases, hasLength(1));
    final secondLease = fake.liveLeases.single;
    expect(secondLease, isNot(same(firstLease)));

    // The first lease's own exitCode future firing late (after it was
    // already released and superseded) must not disturb the second.
    firstLease.simulateUnexpectedExit();
    await Future<void>.delayed(Duration.zero);

    expect(controller.state, RelayKeepAwakeState.active);
    expect(fake.liveLeases, [secondLease]);
    await controller.dispose();
  });

  test(
    '12. a deliberately leaked fake handle makes the SHARED leak verifier '
    'actually fail -- the oracle cannot report green without checking',
    () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();
      // Deliberately skip every release/dispose path -- a leak.

      expect(
        () => verifyNoLiveLeases(fake),
        throwsA(anything),
        reason:
            'proves verifyNoLiveLeases() -- the SAME function every other '
            'test in this file calls -- genuinely fails on a real leak, '
            'not merely a hand-written isEmpty check that could be '
            'forgotten at a new call site',
      );
      // Clean up so this test does not itself leave a dangling Future,
      // then confirm the verifier now passes.
      await fake.liveLeases.single.release();
      verifyNoLiveLeases(fake);
    },
  );

  // BUILD 54 Architect return (2026-09-17), finding 1: stop/shutdown
  // arriving WHILE an acquire is still in flight must never let the
  // late-arriving lease be adopted. The run has already ended (state is
  // idle); the late lease must be released immediately and exactly once,
  // and the controller must remain stopped/disposed.
  group('race: cleanup arriving during an in-flight acquire', () {
    void raceTest(
      String label,
      Future<void> Function(RelayKeepAwakeController controller) cleanup,
    ) {
      test('$label during acquire: the late lease is released exactly once, '
          'controller stays stopped', () async {
        final fake = FakeKeepAwakeInhibitor()..pendingGate = Completer<void>();
        final controller = RelayKeepAwakeController(inhibitor: fake);

        final runFuture = controller.onRunning();
        // Let onRunning()'s synchronous prefix run so it is genuinely
        // acquiring before the cleanup signal arrives.
        await Future<void>.delayed(Duration.zero);
        expect(controller.state, RelayKeepAwakeState.acquiring);

        await cleanup(controller);
        expect(
          controller.state,
          RelayKeepAwakeState.idle,
          reason: 'the run has already ended while acquire is pending',
        );

        // Now let the in-flight acquire actually resolve with a real
        // lease.
        fake.pendingGate!.complete();
        await runFuture;

        expect(
          controller.state,
          RelayKeepAwakeState.idle,
          reason:
              'a late-arriving lease must never flip the stopped '
              'controller back to active',
        );
        verifyNoLiveLeases(fake);
        // An empty tracking list alone does not prove "exactly once" --
        // inspect the actual late lease's own call count.
        final lateLease = fake.allLeases.single;
        expect(
          lateLease.releaseCallCount,
          1,
          reason: 'the late lease must be released exactly once',
        );
      });
    }

    raceTest(
      'Pause',
      (c) => c.onAutopilotStopped(RelayAutopilotStopReason.paused),
    );
    raceTest(
      'an automatic stop reason',
      (c) => c.onAutopilotStopped(RelayAutopilotStopReason.turnError),
    );
    raceTest('Relay close', (c) => c.onRelayClosed());
    raceTest('controller error', (c) => c.onControllerError());
    raceTest('dispose', (c) => c.dispose());

    test('concurrent multi-cleanup during an in-flight acquire still leaves '
        'exactly one release of the late lease', () async {
      final fake = FakeKeepAwakeInhibitor()..pendingGate = Completer<void>();
      final controller = RelayKeepAwakeController(inhibitor: fake);

      final runFuture = controller.onRunning();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, RelayKeepAwakeState.acquiring);

      // Several cleanup signals race each other WHILE still acquiring.
      await Future.wait([
        controller.onAutopilotStopped(RelayAutopilotStopReason.turnError),
        controller.onRelayClosed(),
        controller.dispose(),
      ]);
      expect(controller.state, RelayKeepAwakeState.idle);

      fake.pendingGate!.complete();
      await runFuture;

      expect(controller.state, RelayKeepAwakeState.idle);
      verifyNoLiveLeases(fake);
      expect(fake.allLeases.single.releaseCallCount, 1);
    });
  });

  // BUILD 54 Architect return, finding 2: an unavailable/thrown/
  // unexpectedly-ended attempt must not be retried by ordinary running
  // reconciliation -- a run gets AT MOST ONE acquisition attempt. Only a
  // stop followed by a fresh onRunning() (Continue) permits a new one.
  group('one attempt per run, regardless of outcome', () {
    test('unavailable: repeated running notifications never retry; stop + '
        'Continue permits exactly one new attempt', () async {
      final fake = FakeKeepAwakeInhibitor()..nextAcquireUnavailable = true;
      final controller = RelayKeepAwakeController(inhibitor: fake);

      await controller.onRunning();
      expect(fake.acquireCount, 1);
      await controller.onRunning();
      await controller.onRunning();
      expect(
        fake.acquireCount,
        1,
        reason: 'ordinary reconcile must not retry an unavailable run',
      );

      await controller.onAutopilotStopped(RelayAutopilotStopReason.complete);
      await controller.onRunning();
      expect(fake.acquireCount, 2);
      await controller.dispose();
    });

    test('thrown acquire: repeated running notifications never retry; stop + '
        'Continue permits exactly one new attempt', () async {
      final fake = FakeKeepAwakeInhibitor()
        ..nextAcquireThrows = StateError('simulated launch failure');
      final controller = RelayKeepAwakeController(inhibitor: fake);

      await controller.onRunning();
      expect(fake.acquireCount, 1);
      await controller.onRunning();
      await controller.onRunning();
      expect(
        fake.acquireCount,
        1,
        reason: 'ordinary reconcile must not retry after a thrown acquire',
      );

      await controller.onAutopilotStopped(RelayAutopilotStopReason.complete);
      await controller.onRunning();
      expect(fake.acquireCount, 2);
      await controller.dispose();
    });

    test('unexpected exit: repeated running notifications never retry; stop '
        '+ Continue permits exactly one new attempt', () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);

      await controller.onRunning();
      expect(fake.acquireCount, 1);
      fake.liveLeases.single.simulateUnexpectedExit();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, RelayKeepAwakeState.unavailable);

      await controller.onRunning();
      await controller.onRunning();
      expect(
        fake.acquireCount,
        1,
        reason:
            'ordinary reconcile must not auto-reacquire after an '
            'unexpected exit within the same run',
      );

      await controller.onAutopilotStopped(RelayAutopilotStopReason.complete);
      await controller.onRunning();
      expect(fake.acquireCount, 2);
      expect(fake.liveLeases, hasLength(1));
      await controller.dispose();
      verifyNoLiveLeases(fake);
    });
  });

  // BUILD 54 Architect return, additional robustness: cleanup is
  // fail-safe even when the lease's own release() throws.
  test(
    'a lease whose release() throws never propagates into Pause/close/'
    'error/dispose, and the controller stops believing it owns a lease',
    () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();
      fake.liveLeases.single.throwOnRelease = StateError(
        'simulated platform release failure',
      );

      // A non-terminal stop, so the "Continue still works" check below is
      // meaningful (dispose() is now terminal -- see the dedicated group).
      await controller.onControllerError(); // must not throw

      expect(controller.state, RelayKeepAwakeState.idle);
      verifyNoLiveLeases(fake);

      // A later Continue still works normally afterward.
      await controller.onRunning();
      expect(fake.acquireCount, 2);
      await controller.dispose();
      verifyNoLiveLeases(fake);
    },
  );

  // BUILD 54 final correction (Architect return, 2026-09-17), finding 2:
  // disposal is TERMINAL. Once dispose() begins, no onRunning() call --
  // present or future -- ever starts another attempt again.
  group('dispose is terminal', () {
    test(
      'onRunning() after an ordinary dispose is permanently a no-op',
      () async {
        final fake = FakeKeepAwakeInhibitor();
        final controller = RelayKeepAwakeController(inhibitor: fake);
        await controller.onRunning();
        expect(fake.acquireCount, 1);

        await controller.dispose();
        verifyNoLiveLeases(fake);

        // Every subsequent onRunning() -- any number of times -- stays a
        // no-op forever, unlike an ordinary Pause/stop, which DOES permit
        // a fresh attempt.
        await controller.onRunning();
        await controller.onRunning();
        await controller.onRunning();
        expect(
          fake.acquireCount,
          1,
          reason: 'Continue after dispose must never start a new run',
        );
        expect(controller.state, RelayKeepAwakeState.idle);

        // Repeated dispose remains idempotent.
        await controller.dispose();
        verifyNoLiveLeases(fake);
      },
    );

    test('ordinary Pause still permits a fresh attempt (control: dispose is '
        'the exception, not the rule)', () async {
      final fake = FakeKeepAwakeInhibitor();
      final controller = RelayKeepAwakeController(inhibitor: fake);
      await controller.onRunning();

      await controller.onAutopilotStopped(RelayAutopilotStopReason.paused);
      await controller.onRunning();

      expect(fake.acquireCount, 2, reason: 'Pause is NOT terminal');
      await controller.dispose();
      verifyNoLiveLeases(fake);
    });

    test('dispose() during an in-flight acquire, followed by a stale '
        'onRunning(), never starts a new attempt', () async {
      final fake = FakeKeepAwakeInhibitor()..pendingGate = Completer<void>();
      final controller = RelayKeepAwakeController(inhibitor: fake);

      final runFuture = controller.onRunning();
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, RelayKeepAwakeState.acquiring);

      final disposeFuture = controller.dispose();
      // A stale onRunning() arrives while dispose() and the original
      // acquire are both still in flight.
      await controller.onRunning();

      fake.pendingGate!.complete();
      await Future.wait([runFuture, disposeFuture]);

      expect(controller.state, RelayKeepAwakeState.idle);
      verifyNoLiveLeases(fake);
      expect(
        fake.allLeases.single.releaseCallCount,
        1,
        reason:
            'the late lease from the in-flight acquire is released '
            'exactly once',
      );

      // Every onRunning() after this point remains permanently inert.
      await controller.onRunning();
      expect(fake.acquireCount, 1);
      expect(controller.state, RelayKeepAwakeState.idle);
    });
  });
}
