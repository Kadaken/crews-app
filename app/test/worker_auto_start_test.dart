// BUILD 37 (START 49 correction): a successful Delegate -> Spawn worker
// action must visibly begin its exact seeded prompt once, through the
// ordinary send path, without a second manual Send. `_spawnWorker()` in
// main.dart is a private, multi-step orchestration method (spawn ->
// activate -> load -> conditionally send), so this exercises the real
// production async call boundary it delegates to --
// `startSpawnedWorkerIfNeeded()` in logic.dart -- using a recording send
// callback, so a passing test proves an actual send happened rather than
// only proving a target was selected. main.dart calls this exact function
// with `_sendPromptToSession` at the send site.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _session(String id) {
  return CrewsSession.fromJson({
    'id': id,
    'title': id,
    'agent': 'codex',
    'backend': {'model': 'gpt-5.5', 'effort': 'low'},
  });
}

class _RecordingSend {
  final calls = <(CrewsSession, String)>[];
  Object? throwOn;

  Future<void> call(CrewsSession session, String text) async {
    calls.add((session, text));
    final error = throwOn;
    if (error != null) throw error;
  }
}

void main() {
  test('a newly created worker causes exactly one send with the exact worker '
      'session and the byte-exact prompt', () async {
    final worker = _session('worker-fresh');
    final result = WorkerSpawnResult(session: worker, startNeeded: true);
    final recorder = _RecordingSend();
    const prompt = '  build the proof\n';

    await startSpawnedWorkerIfNeeded(
      spawnResult: result,
      activeSession: worker,
      prompt: prompt,
      sendPrompt: recorder.call,
    );

    expect(recorder.calls, hasLength(1));
    expect(recorder.calls.single.$1.id, worker.id);
    expect(recorder.calls.single.$2, prompt);
  });

  test(
    'an already-running deduplicated result causes zero new sends',
    () async {
      final worker = _session('worker-dedup');
      final result = WorkerSpawnResult(session: worker, startNeeded: false);
      final recorder = _RecordingSend();

      await startSpawnedWorkerIfNeeded(
        spawnResult: result,
        activeSession: worker,
        prompt: 'build the proof',
        sendPrompt: recorder.call,
      );

      expect(recorder.calls, isEmpty);
    },
  );

  test('a freshly created worker sends to the reloaded active session, not a '
      'stale spawn response, when both share the worker id', () async {
    final staleWorker = _session('worker-fresh-2');
    final reloadedWorker = _session('worker-fresh-2');
    final result = WorkerSpawnResult(session: staleWorker, startNeeded: true);
    final recorder = _RecordingSend();

    await startSpawnedWorkerIfNeeded(
      spawnResult: result,
      activeSession: reloadedWorker,
      prompt: 'build the proof',
      sendPrompt: recorder.call,
    );

    expect(recorder.calls, hasLength(1));
    expect(identical(recorder.calls.single.$1, reloadedWorker), isTrue);
  });

  test('a mismatched active session (different id) never redirects the send '
      'to the wrong session', () async {
    final worker = _session('worker-fresh-3');
    final unrelatedActive = _session('some-other-session');
    final result = WorkerSpawnResult(session: worker, startNeeded: true);
    final recorder = _RecordingSend();

    await startSpawnedWorkerIfNeeded(
      spawnResult: result,
      activeSession: unrelatedActive,
      prompt: 'build the proof',
      sendPrompt: recorder.call,
    );

    expect(recorder.calls, hasLength(1));
    expect(recorder.calls.single.$1.id, worker.id);
  });

  test('a pre-start failure propagates to the caller rather than being '
      'swallowed as a false success', () async {
    final worker = _session('worker-fresh-4');
    final result = WorkerSpawnResult(session: worker, startNeeded: true);
    final recorder = _RecordingSend()..throwOn = StateError('send failed');

    await expectLater(
      startSpawnedWorkerIfNeeded(
        spawnResult: result,
        activeSession: null,
        prompt: 'build the proof',
        sendPrompt: recorder.call,
      ),
      throwsA(isA<StateError>()),
    );
    expect(recorder.calls, hasLength(1));
  });
}
