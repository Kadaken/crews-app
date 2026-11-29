// BUILD 54: the supported Linux keep-awake adapter, behind the exact same
// RelayKeepAwakeInhibitor/RelayKeepAwakeLease contract relay_keep_awake.dart
// defines. Platform process details live ONLY here -- never in the pure
// lifecycle controller, never in a widget.
//
// Locked constraint (START 89): Crews may only acquire and release its OWN
// inhibitor hold. Release NEVER requests sleep/suspend/hibernate/lock/
// screen-blanking and NEVER reads or changes the owner's power settings --
// the laptop's ordinary always-awake policy is wholly the OS/user's own.
// This adapter only ever starts and stops one `systemd-inhibit` process it
// itself launched; it issues no other command.
import 'dart:async';
import 'dart:io';

import 'relay_keep_awake.dart';

/// Starts a process, injectable so tests never launch a real one. Matches
/// the one call shape this adapter needs -- not a general process-runner
/// abstraction.
typedef ProcessStarter =
    Future<Process> Function(String executable, List<String> arguments);

Future<Process> defaultProcessStarter(
  String executable,
  List<String> arguments,
) => Process.start(executable, arguments);

/// The desktop-supported Linux boundary: `systemd-inhibit --what=idle:sleep
/// --who=IDENTITY --why=REASON --mode=block cat`. `cat` holds stdin
/// open and never exits on its own, so the whole inhibitor command is held
/// exactly as long as this adapter's lease is open; closing `cat`'s stdin
/// is what lets it -- and therefore `systemd-inhibit` -- exit. No
/// `sleep infinity`, no polling loop, no wait/search loop that could ever
/// match its own command line.
class LinuxSystemdInhibitInhibitor implements RelayKeepAwakeInhibitor {
  LinuxSystemdInhibitInhibitor({
    this.startProcess = defaultProcessStarter,
    this.binary = 'systemd-inhibit',
    this.identity = 'Crews',
    this.gracefulCloseTimeout = const Duration(seconds: 2),
    // BUILD 54 Architect return, 2026-09-17: a SECOND, independent bound
    // for the post-kill wait -- the graceful window's own timeout callback
    // is not itself timed, so awaiting exitCode() again inside it could
    // hang forever if kill() fails or the process refuses to die. This
    // second bound is what keeps release() from ever hanging.
    this.killConfirmationTimeout = const Duration(seconds: 2),
    // BUILD 54 final correction (Architect return, 2026-09-17): a THIRD,
    // independent bound for a best-effort final SIGKILL escalation, tried
    // only after the default kill() signal's own bound has also elapsed.
    this.sigkillConfirmationTimeout = const Duration(seconds: 2),
  });

  final ProcessStarter startProcess;
  final String binary;
  final String identity;
  final Duration gracefulCloseTimeout;
  final Duration killConfirmationTimeout;
  final Duration sigkillConfirmationTimeout;

  @override
  Future<RelayKeepAwakeAcquireResult> acquire({required String reason}) async {
    // BUILD 54 requirement 8: a missing binary (or any other launch
    // failure) fails safe as unavailable -- never an exception into
    // Relay.
    try {
      final process = await startProcess(binary, [
        '--what=idle:sleep',
        '--who=$identity',
        '--why=$reason',
        '--mode=block',
        'cat',
      ]);
      return RelayKeepAwakeAcquired(
        LinuxInhibitLease(
          process,
          gracefulCloseTimeout: gracefulCloseTimeout,
          killConfirmationTimeout: killConfirmationTimeout,
          sigkillConfirmationTimeout: sigkillConfirmationTimeout,
        ),
      );
    } catch (error) {
      return RelayKeepAwakeUnavailable(
        'systemd-inhibit could not be started: $error',
      );
    }
  }
}

class LinuxInhibitLease implements RelayKeepAwakeLease {
  LinuxInhibitLease(
    this._process, {
    required this.gracefulCloseTimeout,
    required this.killConfirmationTimeout,
    required this.sigkillConfirmationTimeout,
  }) {
    // The held `cat` -- and so systemd-inhibit -- exiting on its own
    // (killed externally, the desktop session ending, etc.) is an
    // UNEXPECTED end; [ended] fires either way, and release() below
    // completes it too when the end was requested.
    unawaited(
      _process.exitCode.then((_) {
        if (!_endedCompleter.isCompleted) _endedCompleter.complete();
      }),
    );
  }

  final Process _process;
  final Duration gracefulCloseTimeout;
  final Duration killConfirmationTimeout;
  final Duration sigkillConfirmationTimeout;
  final _endedCompleter = Completer<void>();
  bool _released = false;

  /// Best-effort, informational only: false when release() could not
  /// truthfully confirm the process actually exited within either bound
  /// (kill() may have failed, or the process refused to die). Never used
  /// to decide whether to poll, search by command line, kill any other
  /// process, request sleep, or mutate power settings -- release() always
  /// returns either way, exactly once.
  bool? get lastReleaseConfirmedExit => _lastReleaseConfirmedExit;
  bool? _lastReleaseConfirmedExit;

  @override
  Future<void> get ended => _endedCompleter.future;

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    // Closing stdin is the ONLY signal this adapter ever sends first:
    // `cat` reads until EOF, then exits, and systemd-inhibit's
    // `--mode=block` hold ends with it -- no power-setting call of any
    // kind, satisfying the locked START 89 constraint structurally, not
    // by convention.
    try {
      await _process.stdin.close();
    } catch (_) {
      // The process may already be gone; nothing further to signal.
    }

    var confirmedExit = await _awaitExit(gracefulCloseTimeout);
    if (!confirmedExit) {
      // Bounded fallback: terminate ONLY the exact process object this
      // adapter started -- never a search/match-by-name kill.
      _process.kill();
      confirmedExit = await _awaitExit(killConfirmationTimeout);
    }
    if (!confirmedExit) {
      // BUILD 54 final correction (Architect return, 2026-09-17):
      // best-effort final escalation to SIGKILL, still targeting ONLY
      // this same exact Process object -- never a name/PID/process-group
      // search, never any other process, never a power-setting call.
      // Its own bounded confirmation, same as every prior tier.
      _process.kill(ProcessSignal.sigkill);
      confirmedExit = await _awaitExit(sigkillConfirmationTimeout);
    }
    _lastReleaseConfirmedExit = confirmedExit;
    if (!_endedCompleter.isCompleted) _endedCompleter.complete();
  }

  /// True the moment [_process]'s exitCode is known (already resolved, or
  /// resolves within [timeout]); false only when [timeout] elapses first
  /// -- never an unbounded wait, regardless of what a prior kill() call
  /// returned or whether the process ever truly exits.
  Future<bool> _awaitExit(Duration timeout) async {
    try {
      await _process.exitCode.timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Other platforms fail safe as unavailable -- no process is ever
/// started, so there is nothing platform-specific to release.
class UnsupportedPlatformInhibitor implements RelayKeepAwakeInhibitor {
  const UnsupportedPlatformInhibitor();

  @override
  Future<RelayKeepAwakeAcquireResult> acquire({required String reason}) async {
    return const RelayKeepAwakeUnavailable(
      'keep-awake is only supported on Linux',
    );
  }
}

/// The one platform-selection seam. Production callers (parked with the
/// shell UI in this BUILD) use this instead of constructing an adapter
/// directly.
RelayKeepAwakeInhibitor createPlatformKeepAwakeInhibitor() {
  if (Platform.isLinux) return LinuxSystemdInhibitInhibitor();
  return const UnsupportedPlatformInhibitor();
}
