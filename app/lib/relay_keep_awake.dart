// BUILD 54: the shell-independent keep-awake lifecycle (approved queue
// item 12 / feature-plan item 4). Crews may inhibit idle/sleep only while
// Relay autopilot is actually running. This file is the pure contract and
// lifecycle controller -- no platform process details, no widgets, no
// second stop-reason enum (reuses BUILD 51's RelayAutopilotStopReason
// exactly). The supported Linux implementation lives in
// relay_keep_awake_linux.dart, behind the same narrow
// [RelayKeepAwakeInhibitor] contract this file defines.
import 'dart:async';

import 'main.dart' show RelayAutopilotStopReason;

/// One narrow injectable inhibitor contract. Asynchronous acquire, with
/// explicit release/close semantics on the returned lease -- no polling,
/// no global mutable state here.
abstract class RelayKeepAwakeInhibitor {
  /// [reason] is the plain, human-readable identity/reason string a real
  /// desktop inhibitor shows (e.g. in a systemd-inhibit listing). Never
  /// throws for an ordinary "not available on this platform" outcome --
  /// that is [RelayKeepAwakeUnavailable], not an exception. May still
  /// throw for a genuine unexpected failure; callers must treat that as
  /// fail-safe too (see [RelayKeepAwakeController]).
  Future<RelayKeepAwakeAcquireResult> acquire({required String reason});
}

/// A live inhibitor lease. At most one is ever owned by the lifecycle
/// controller at a time.
abstract class RelayKeepAwakeLease {
  /// Completes when this lease ends, for ANY reason -- an explicit
  /// [release] call, or the underlying inhibitor process/handle ending on
  /// its own (BUILD 54 requirement 6: "if a lease ends unexpectedly,
  /// clear ownership truthfully"). Never completes with an error --
  /// ending is always a plain fact, not a failure to report upward.
  Future<void> get ended;

  /// Idempotent: a second call while already released is a no-op. Must
  /// leave no half-owned handle -- see BUILD 54 requirement 5. May throw
  /// (e.g. a real platform release failing) -- [RelayKeepAwakeController]
  /// treats that as fail-safe too, never propagating it into Pause,
  /// close, error, or dispose.
  Future<void> release();
}

/// The result of one [RelayKeepAwakeInhibitor.acquire] call. Sealed so a
/// caller cannot forget the failure case.
sealed class RelayKeepAwakeAcquireResult {
  const RelayKeepAwakeAcquireResult();
}

class RelayKeepAwakeAcquired extends RelayKeepAwakeAcquireResult {
  const RelayKeepAwakeAcquired(this.lease);
  final RelayKeepAwakeLease lease;
}

/// Fail-safe outcome: no platform support, missing binary, or any other
/// reason acquisition could not happen. [reason] is plain text suitable
/// for later UI reporting (not built in this BUILD). Never blocks or
/// stops Relay -- see [RelayKeepAwakeController.onRunning].
class RelayKeepAwakeUnavailable extends RelayKeepAwakeAcquireResult {
  const RelayKeepAwakeUnavailable(this.reason);
  final String reason;
}

/// Lifecycle state a later, still-parked plain-UI report can read.
enum RelayKeepAwakeState {
  /// No lease owned, and none in flight.
  idle,

  /// An [RelayKeepAwakeInhibitor.acquire] call is in flight.
  acquiring,

  /// A lease is owned and believed live.
  active,

  /// The most recent acquire attempt could not produce a lease (fail-safe
  /// outcome, or a thrown exception treated the same way).
  unavailable,
}

/// The one lifecycle controller: a running transition acquires AT MOST
/// ONCE PER RUN -- whether that one attempt succeeds, is unavailable,
/// throws, or later ends unexpectedly, repeating [onRunning] for the SAME
/// run never tries again. Every stop/close/error/dispose path ends the
/// current run and releases exactly once, idempotently, even if several
/// such signals race or repeat, or arrive WHILE an acquire is still in
/// flight (BUILD 54 Architect return, 2026-09-17: a late-arriving lease
/// for an already-ended run is released immediately and exactly once,
/// never adopted). Owns at most one live lease at any time.
///
/// Deliberately unaware of the shell, widgets, or any autopilot-driving
/// loop -- a caller (parked with the shell UI in this BUILD) calls
/// [onRunning] when Relay autopilot actually starts running, and one of
/// the stop/close/error/dispose methods on every path that ends it. Only
/// a stop followed by a fresh [onRunning] (the future Continue path)
/// starts a new attempt -- UNLESS [dispose] has begun, which is terminal:
/// no [onRunning] call, present or future, ever starts another attempt
/// again.
class RelayKeepAwakeController {
  RelayKeepAwakeController({
    required this.inhibitor,
    this.reason = 'Crews Relay autopilot running',
  });

  final RelayKeepAwakeInhibitor inhibitor;
  final String reason;

  RelayKeepAwakeLease? _lease;
  RelayKeepAwakeState _state = RelayKeepAwakeState.idle;

  // The current run's identity. Bumped by every stop/close/error/dispose
  // path, so an acquire started under an earlier run can recognize, once
  // it resolves, that its run has already ended -- the fix for the
  // Architect-return race (stop/shutdown arriving mid-acquire).
  int _runId = 0;

  // Whether THIS run has already made its one allowed acquire attempt,
  // regardless of outcome. Reset only when a run ends (a stop bumps
  // [_runId] and clears this), so ordinary running reconciliation after
  // an unavailable/thrown/unexpectedly-ended attempt never tries again
  // within the same run -- the fix for the Architect-return
  // ordinary-reconcile-retries bug.
  bool _attemptedThisRun = false;

  // BUILD 54 final correction (Architect return, 2026-09-17): once true,
  // disposal is TERMINAL -- every present or future onRunning() is a
  // no-op forever, never just "no-op for the current run". Continue
  // after an ordinary Pause/automatic stop still starts a new run;
  // Continue after dispose never does.
  bool _disposed = false;

  RelayKeepAwakeState get state => _state;

  /// Call when Relay autopilot transitions into actually running.
  /// Idempotent within one run: a lease already owned, an acquire already
  /// in flight, OR this run having already made its one attempt (even if
  /// that attempt ended in unavailable/thrown/unexpected-exit) makes this
  /// a no-op -- repeated running notifications, widget rebuilds, or
  /// repeated state reconciliation never acquire twice or retry a failed
  /// attempt within the same run. Safe to call again after a stop has
  /// ended the run (Continue/restart) -- that DOES make a fresh attempt.
  /// A no-op forever once [dispose] has begun.
  Future<void> onRunning() async {
    if (_disposed || _attemptedThisRun) return;
    _attemptedThisRun = true;
    final myRun = _runId;
    _state = RelayKeepAwakeState.acquiring;
    RelayKeepAwakeAcquireResult result;
    try {
      result = await inhibitor.acquire(reason: reason);
    } catch (_) {
      // BUILD 54 requirement 5: acquisition failure is fail-safe -- never
      // propagates into Relay, never leaves a half-owned handle.
      if (myRun == _runId) _state = RelayKeepAwakeState.unavailable;
      return;
    }
    if (myRun != _runId) {
      // The run this acquire started for has already ended (a stop,
      // close, error, or dispose arrived while acquire() was still in
      // flight). This controller has already reported idle for the
      // current run and must not retroactively adopt a late lease --
      // release it immediately, exactly once, and touch nothing else.
      if (result case RelayKeepAwakeAcquired(lease: final lease)) {
        await _safeRelease(lease);
      }
      return;
    }
    switch (result) {
      case RelayKeepAwakeAcquired(lease: final lease):
        _lease = lease;
        _state = RelayKeepAwakeState.active;
        // BUILD 54 requirement 6: an unexpected end clears ownership
        // truthfully -- never a poll, never an automatic reacquire (see
        // _attemptedThisRun, which stays true for this run).
        unawaited(lease.ended.then((_) => _onLeaseEnded(lease, myRun)));
      case RelayKeepAwakeUnavailable():
        _state = RelayKeepAwakeState.unavailable;
    }
  }

  /// Every automatic BUILD 51 [RelayAutopilotStopReason] (including
  /// [RelayAutopilotStopReason.paused]) ends the run and releases the
  /// lease the same way. [reason] is accepted for the caller's own
  /// logging/reporting; the release itself is uniform across every
  /// reason.
  Future<void> onAutopilotStopped(RelayAutopilotStopReason reason) => _stop();

  /// The Relay pair/crew itself closing.
  Future<void> onRelayClosed() => _stop();

  /// An error surfaced by the controller driving Relay (distinct from an
  /// autopilot stop reason -- e.g. a turn error the caller reports before
  /// this method runs).
  Future<void> onControllerError() => _stop();

  /// Widget dispose / app shutdown cleanup. Terminal: after this begins,
  /// every present or future [onRunning] call -- including one already
  /// racing an in-flight acquire -- is permanently a no-op. Repeated
  /// dispose remains idempotent, same as every other cleanup path.
  Future<void> dispose() async {
    // Set synchronously, before any await, so disposal is terminal from
    // the instant it "begins" -- even a stale onRunning() that fires
    // before _stop()'s own await resolves sees it.
    _disposed = true;
    await _stop();
  }

  Future<void> _stop() async {
    // Bumped and reset synchronously, before any await, so several
    // cleanup signals racing or repeating (requirement 8) each see the
    // run already ended and ownership already cleared, and become no-ops
    // past this line. Bumping [_runId] here -- even when no lease is yet
    // owned -- is what lets a still-in-flight onRunning() recognize its
    // run has ended once its acquire finally resolves.
    _runId++;
    _attemptedThisRun = false;
    final lease = _lease;
    _lease = null;
    _state = RelayKeepAwakeState.idle;
    if (lease == null) return;
    await _safeRelease(lease);
  }

  Future<void> _safeRelease(RelayKeepAwakeLease lease) async {
    try {
      await lease.release();
    } catch (_) {
      // Additional robustness (Architect return): a lease whose release()
      // throws must never propagate into Pause/close/error/dispose, and
      // ownership is already relinquished by the caller before this runs.
    }
  }

  void _onLeaseEnded(RelayKeepAwakeLease lease, int runId) {
    // A stale callback from a run that has already ended (a fresh
    // onRunning() may have already started a NEW run/lease by the time
    // this fires, OR this run ended via _stop()/dispose(), which already
    // bumped [_runId]) must never clear the CURRENT run's state -- this
    // guard is what makes an EXPECTED end (released through _stop()) a
    // silent no-op here, leaving only genuinely unexpected ends to reach
    // the line below.
    if (runId != _runId) return;
    if (!identical(_lease, lease)) return;
    _lease = null;
    // BUILD 54 final correction (Architect return, 2026-09-17): an
    // unexpected loss within the CURRENT run is not truthfully "idle" --
    // the run is still active, its one acquisition attempt is spent, and
    // Crews is no longer holding the computer awake. `unavailable` is the
    // truthful state for later UI; ordinary reconcile still must not
    // reacquire (see _attemptedThisRun, untouched here), and only an
    // explicit stop plus Continue may.
    _state = RelayKeepAwakeState.unavailable;
  }
}
