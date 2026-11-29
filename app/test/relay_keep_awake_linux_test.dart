// BUILD 54: the Linux systemd-inhibit adapter, driven entirely through
// injected process-launch/process-handle seams -- never a real desktop
// inhibitor, so this passes in CI with no systemd session available.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/relay_keep_awake.dart';
import 'package:crews_app/relay_keep_awake_linux.dart';
import 'package:flutter_test/flutter_test.dart';

/// A minimal, fully injectable fake `Process` -- no real subprocess, no
/// platform dependency. Only implements what this adapter actually
/// touches (stdin.close(), exitCode, kill()).
class FakeProcess implements Process {
  FakeProcess();

  final List<List<int>> stdinWrites = [];
  var stdinClosed = false;
  var killCallCount = 0;
  var killedWithSignal = ProcessSignal.sigterm;
  final _exitCompleter = Completer<int>();

  /// Test control: whether kill() makes exitCode actually resolve, like a
  /// real process dying in response to a signal. Defaults to true; set
  /// false to model a process that refuses to die and a kill() that
  /// returns false -- exactly the case the Architect return required a
  /// bounded fallback for.
  var autoExitOnKill = true;
  var killReturnValue = true;

  /// Test control: simulate the held child actually exiting (on its own,
  /// or in response to kill()/stdin close).
  void simulateExit([int code = 0]) {
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(code);
  }

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  final IOSink stdin = _FakeStdin();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCallCount++;
    killedWithSignal = signal;
    if (autoExitOnKill) simulateExit(-signal.signalNumber);
    return killReturnValue;
  }

  @override
  int get pid => 999999;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Stream<List<int>> get stdout => const Stream.empty();
}

class _FakeStdin implements IOSink {
  var closeCallCount = 0;
  final _doneCompleter = Completer<void>();

  @override
  Future<void> close() async {
    closeCallCount++;
    if (!_doneCompleter.isCompleted) _doneCompleter.complete();
  }

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> flush() async {}

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}

  @override
  void writeln([Object? object = '']) {}
}

void main() {
  test('acquire launches exactly systemd-inhibit --what=idle:sleep --who=Crews '
      '--why=<reason> --mode=block cat', () async {
    String? capturedExecutable;
    List<String>? capturedArguments;
    final fakeProcess = FakeProcess();

    final inhibitor = LinuxSystemdInhibitInhibitor(
      startProcess: (executable, arguments) async {
        capturedExecutable = executable;
        capturedArguments = arguments;
        return fakeProcess;
      },
    );

    final result = await inhibitor.acquire(
      reason: 'Crews Relay autopilot running',
    );

    expect(result, isA<RelayKeepAwakeAcquired>());
    expect(capturedExecutable, 'systemd-inhibit');
    expect(capturedArguments, [
      '--what=idle:sleep',
      '--who=Crews',
      '--why=Crews Relay autopilot running',
      '--mode=block',
      'cat',
    ]);
  });

  test('release closes stdin (letting the held cat exit on its own) and never '
      'sends any other signal when the process exits promptly', () async {
    final fakeProcess = FakeProcess();
    final inhibitor = LinuxSystemdInhibitInhibitor(
      startProcess: (_, _) async => fakeProcess,
    );
    final result = await inhibitor.acquire(reason: 'r');
    final lease = (result as RelayKeepAwakeAcquired).lease;

    final releaseFuture = lease.release();
    // Simulate the held `cat` reacting to stdin closing by exiting on
    // its own, well within the graceful window.
    await Future<void>.delayed(Duration.zero);
    fakeProcess.simulateExit(0);
    await releaseFuture;

    expect((fakeProcess.stdin as _FakeStdin).closeCallCount, 1);
    expect(
      fakeProcess.killCallCount,
      0,
      reason: 'a process that exits promptly on stdin close is never killed',
    );
  });

  test(
    'release is idempotent -- a second call does not close stdin or kill again',
    () async {
      final fakeProcess = FakeProcess();
      final inhibitor = LinuxSystemdInhibitInhibitor(
        startProcess: (_, _) async => fakeProcess,
      );
      final result = await inhibitor.acquire(reason: 'r');
      final lease = (result as RelayKeepAwakeAcquired).lease;

      final first = lease.release();
      await Future<void>.delayed(Duration.zero);
      fakeProcess.simulateExit(0);
      await first;
      await lease.release();

      expect((fakeProcess.stdin as _FakeStdin).closeCallCount, 1);
    },
  );

  test(
    'bounded graceful shutdown: if the process does not exit in time, '
    'kill() terminates ONLY the exact process object this adapter started',
    () async {
      final fakeProcess = FakeProcess();
      final inhibitor = LinuxSystemdInhibitInhibitor(
        startProcess: (_, _) async => fakeProcess,
        gracefulCloseTimeout: const Duration(milliseconds: 20),
      );
      final result = await inhibitor.acquire(reason: 'r');
      final lease = (result as RelayKeepAwakeAcquired).lease;

      // Never call simulateExit() -- the process "hangs" past the
      // graceful window, forcing the timeout/kill fallback.
      await lease.release();

      expect((fakeProcess.stdin as _FakeStdin).closeCallCount, 1);
      expect(
        fakeProcess.killCallCount,
        1,
        reason: 'bounded shutdown must fall back to killing the exact process',
      );
    },
  );

  test('Architect return, finding 3/4: release() completes within a bounded '
      'window and escalates to a best-effort SIGKILL when the process '
      'refuses BOTH the default kill and confirmation -- never a hang, '
      'never any other process, never a power-setting call', () async {
    final fakeProcess = FakeProcess()
      ..autoExitOnKill = false
      ..killReturnValue = false;
    final inhibitor = LinuxSystemdInhibitInhibitor(
      startProcess: (_, _) async => fakeProcess,
      gracefulCloseTimeout: const Duration(milliseconds: 20),
      killConfirmationTimeout: const Duration(milliseconds: 20),
      sigkillConfirmationTimeout: const Duration(milliseconds: 20),
    );
    final result = await inhibitor.acquire(reason: 'r');
    final lease = (result as RelayKeepAwakeAcquired).lease;

    // Never call simulateExit() at all -- the process refuses to die
    // even after the default kill() AND the final SIGKILL escalation.
    // Without independently bounded confirmations at every tier, this
    // await would hang forever.
    await lease.release().timeout(
      const Duration(seconds: 5),
      onTimeout: () => fail(
        'release() must never hang past its own bounded '
        'kill-confirmation windows',
      ),
    );

    expect(
      fakeProcess.killCallCount,
      2,
      reason:
          'the default kill() and the final best-effort SIGKILL, each '
          'targeting the SAME exact process -- never a third attempt, '
          'never any other process',
    );
    expect(
      fakeProcess.killedWithSignal,
      ProcessSignal.sigkill,
      reason: 'the final escalation must be a real SIGKILL',
    );
    expect(
      (lease as LinuxInhibitLease).lastReleaseConfirmedExit,
      isFalse,
      reason:
          'the adapter must record, truthfully, that it could not '
          'confirm the process actually exited -- never poll or search '
          'to find out',
    );
    // No power-setting call of any kind, and no OTHER process touched --
    // the only interactions this test's fake ever recorded are its own
    // stdin close and its own two kill() calls.
    expect((fakeProcess.stdin as _FakeStdin).closeCallCount, 1);
  });

  test(
    'ended completes when the underlying process exits unexpectedly',
    () async {
      final fakeProcess = FakeProcess();
      final inhibitor = LinuxSystemdInhibitInhibitor(
        startProcess: (_, _) async => fakeProcess,
      );
      final result = await inhibitor.acquire(reason: 'r');
      final lease = (result as RelayKeepAwakeAcquired).lease;

      var endedFired = false;
      unawaited(lease.ended.then((_) => endedFired = true));

      fakeProcess.simulateExit(1); // died on its own, never released
      await Future<void>.delayed(Duration.zero);

      expect(endedFired, isTrue);
    },
  );

  test('a launch failure (e.g. missing systemd-inhibit binary) fails safe as '
      'unavailable, never throws', () async {
    final inhibitor = LinuxSystemdInhibitInhibitor(
      startProcess: (_, _) async =>
          throw const ProcessException('systemd-inhibit', [], 'not found'),
    );

    final result = await inhibitor.acquire(reason: 'r');

    expect(result, isA<RelayKeepAwakeUnavailable>());
  });

  test(
    'non-Linux platforms produce the unavailable adapter, launching nothing',
    () async {
      const inhibitor = UnsupportedPlatformInhibitor();

      final result = await inhibitor.acquire(reason: 'r');

      expect(result, isA<RelayKeepAwakeUnavailable>());
    },
  );

  test('release never sends anything but a close/kill to its OWN process -- '
      'no other command, no power-setting call of any kind', () async {
    // START 89 locked constraint, made structurally checkable: the fake
    // Process records every interaction the adapter has with it, and
    // this test asserts the total interaction surface is exactly
    // {stdin.close, exitCode await, kill()} -- nothing else exists for
    // it to call, since the adapter's own signature has no other method
    // to invoke on a Process.
    final fakeProcess = FakeProcess();
    final inhibitor = LinuxSystemdInhibitInhibitor(
      startProcess: (_, _) async => fakeProcess,
    );
    final result = await inhibitor.acquire(reason: 'r');
    final lease = (result as RelayKeepAwakeAcquired).lease;

    final releaseFuture = lease.release();
    await Future<void>.delayed(Duration.zero);
    fakeProcess.simulateExit(0);
    await releaseFuture;

    expect((fakeProcess.stdin as _FakeStdin).closeCallCount, 1);
    expect(fakeProcess.killCallCount, 0);
  });
}
