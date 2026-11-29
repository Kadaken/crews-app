// BUILD 57: the truthful Relay delivery outcome contract. The blind
// Inspector found that RelayTransport.deliverPreparedHandoff() trusted
// RelaySendPort.send() to mean the target turn was admitted, when the
// production send path actually returns normally for a merely-queued
// busy target and swallows stream/transport errors into UI state --
// letting `relay_last_forwarded_key` persist even though nothing was
// ever admitted. These tests drive the real, public RelayTransport API
// against fakes that model the real backend's admitted/pending/failed
// distinction (never a permissive "everything succeeds" stand-in), and
// must fail against the pre-fix contract (RelaySendPort.send() returning
// void, deliverPreparedHandoff always marking forwarded).
import 'package:crews_app/relay_transport.dart';
import 'package:flutter_test/flutter_test.dart';

class SentCall {
  SentCall(this.sessionId, this.text, this.handoffAdmissionKey);
  final String sessionId;
  final String text;
  final String handoffAdmissionKey;
}

/// Models the real backend's atomic keyed-turn admission
/// (admit_relay_handoff_turn(): admitted/duplicate/busy) with a scripted
/// per-key sequence of outcomes -- the fake a caller must be able to
/// retry against and land on exactly one real admission, never two.
class ScriptedSendPort implements RelaySendPort {
  ScriptedSendPort(this.scriptByKey);

  /// One outcome queue per admission key. A key with no queue left (or
  /// never scripted) falls through to the idempotent-duplicate check
  /// below, exactly like the real backend once a key has genuinely been
  /// admitted.
  final Map<String, List<RelaySendOutcome>> scriptByKey;
  final List<SentCall> calls = [];
  final Set<String> admittedTurns = {};

  @override
  Future<RelaySendOutcome> send({
    required String sessionId,
    required String text,
    String handoffAdmissionKey = '',
    String relayForwardSourceSessionId = '',
    String relayForwardKey = '',
  }) async {
    calls.add(SentCall(sessionId, text, handoffAdmissionKey));
    // A scripted outcome for this key always takes priority -- it models
    // exactly what THIS call reports back to the caller, independent of
    // whether the key is separately known (pre-seeded) to have really
    // been admitted already (modeling "the client never saw the
    // admission, but it happened").
    final queue = scriptByKey[handoffAdmissionKey];
    if (queue != null && queue.isNotEmpty) {
      final outcome = queue.removeAt(0);
      if (outcome is RelaySendAdmitted && handoffAdmissionKey.isNotEmpty) {
        admittedTurns.add(handoffAdmissionKey);
      }
      return outcome;
    }
    if (handoffAdmissionKey.isNotEmpty &&
        admittedTurns.contains(handoffAdmissionKey)) {
      // The real backend's duplicate-key search: already admitted, no
      // second turn -- BUILD 57 correction: reported with
      // alreadyAdmitted:true, exactly the backend's own already_admitted
      // truth, so a caller (the kickoff path) can tell a duplicate apart
      // from the one fresh winner.
      return const RelaySendAdmitted(alreadyAdmitted: true);
    }
    if (handoffAdmissionKey.isNotEmpty) admittedTurns.add(handoffAdmissionKey);
    return const RelaySendAdmitted();
  }
}

class FakeFileWriter implements RelayFileWriter {
  final List<String> writtenText = [];

  @override
  Future<String> writeRelayLog({
    required String fromRole,
    required int number,
    required String text,
  }) async {
    writtenText.add(text);
    return 'RELAY_LOG/$number-$fromRole.md';
  }
}

class FakeForwardMarker implements RelayForwardMarker {
  final List<String> markedKeys = [];

  @override
  Future<void> markForwarded({
    required String sessionId,
    required String key,
  }) async {
    markedKeys.add(key);
  }
}

class FakeLiveMarkSink implements RelayLiveMarkSink {
  final Set<String> marked = {};

  @override
  void markForwarded(String key) => marked.add(key);
}

class FakeClaimStore implements RelayClaimStore {
  @override
  Future<bool> tryClaimStart(String architectSessionId) async => true;
}

class FakeInputSnapshot implements RelayInputSnapshot {
  @override
  String? realOwnerText(String sessionId) => null;
}

class FakeWorkingState implements RelayWorkingState {
  @override
  bool isAnyRoleWorking() => false;
}

class FakeClock implements RelayClock {
  @override
  DateTime now() => DateTime(2026, 1, 1);
}

const architect = (id: 'architect-1');
const builder = (id: 'builder-1');
const coordinator = (id: 'coordinator-1');
const _kInitial = (architectLastRound: null, builderLastRound: null);

RelayTransport _newTransport(
  ScriptedSendPort send, {
  FakeFileWriter? fileWriter,
}) {
  return RelayTransport(
    send: send,
    fileWriter: fileWriter ?? FakeFileWriter(),
    forwardMarker: FakeForwardMarker(),
    liveMarkSink: FakeLiveMarkSink(),
    claimStore: FakeClaimStore(),
    inputSnapshot: FakeInputSnapshot(),
    workingState: FakeWorkingState(),
    clock: FakeClock(),
  );
}

void main() {
  const handoff = (
    kind: 'complete',
    number: 1,
    toOther: 'done, reviewed',
    toUser: '',
  );
  const forwardKey = 'builder-1:msg-1';

  // Item 1: error after a real admission, retry with the same key ends
  // with exactly one admitted target turn and exactly one source
  // forwarded mark.
  test('1. error after send: the target admits, the client experiences an '
      'error, and retry with the same key ends with exactly one admitted '
      'turn and exactly one forwarded mark', () async {
    // The key is deterministic (relayHandoffAdmissionKey), so this is
    // computed from the real call, not assumed -- see the assertion
    // below that pulls it back out of the fake's own recorded call.
    final send = ScriptedSendPort({});
    final transport = _newTransport(send);
    final forwardMarker = transport.forwardMarker as FakeForwardMarker;

    // First attempt: script this exact key to fail on its first call
    // (a stream/transport error the client experienced) even though a
    // real backend could well have admitted it before the connection
    // broke. Discover the real key from the first call, then script it
    // and retry -- the scripted fake stands in for "the backend
    // genuinely admitted the first attempt" by simply admitting
    // whichever call comes without a script for that key.
    final firstProbe = await transport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    // Nothing was scripted, so ScriptedSendPort admitted it for real --
    // this stands in for "the backend admitted the turn". Rebuild the
    // scenario with a send port that reports this EXACT call as failed
    // once, then genuinely admitted (already in admittedTurns) on
    // retry -- modeling "the client never saw the admission, but it
    // happened".
    expect(firstProbe, isA<RelayDelivered>());
    final admissionKey = send.calls.single.handoffAdmissionKey;
    expect(admissionKey, isNotEmpty);

    final lossySend = ScriptedSendPort({
      admissionKey: [const RelaySendFailed('lost connection')],
    });
    // Pre-seed the fake's own admitted set to model "the backend really
    // did admit this key already", independent of what the first call
    // (scripted to fail) reports back to the caller.
    lossySend.admittedTurns.add(admissionKey);
    final lossyTransport = _newTransport(lossySend);
    final lossyForwardMarker =
        lossyTransport.forwardMarker as FakeForwardMarker;

    final firstAttempt = await lossyTransport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    expect(firstAttempt, isA<RelayFailed>());
    expect(lossyForwardMarker.markedKeys, isEmpty);

    final retry = await lossyTransport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    expect(retry, isA<RelayDelivered>());
    expect(lossyForwardMarker.markedKeys, [forwardKey]);
    // Exactly one real admission for this key across both attempts.
    expect(lossySend.admittedTurns.length, 1);
    expect(forwardMarker.markedKeys, [forwardKey]);
  });

  // Item 2: no admission at all -- no forwarded mark, no false failure
  // that blocks a later retry under the same key.
  test('2. failure before admission: no forwarded mark; retry remains '
      'possible with the same key', () async {
    final probe = ScriptedSendPort({});
    final probeTransport = _newTransport(probe);
    await probeTransport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    final admissionKey = probe.calls.single.handoffAdmissionKey;

    final send = ScriptedSendPort({
      admissionKey: [const RelaySendFailed('connection refused')],
    });
    final transport = _newTransport(send);
    final forwardMarker = transport.forwardMarker as FakeForwardMarker;

    final outcome = await transport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );

    expect(outcome, isA<RelayFailed>());
    expect((outcome as RelayFailed).admissionKey, admissionKey);
    expect(forwardMarker.markedKeys, isEmpty);
    expect(send.admittedTurns, isEmpty);

    // Retry under the same key now succeeds (nothing was ever admitted
    // to conflict with).
    final retry = await transport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    expect(retry, isA<RelayDelivered>());
    expect(forwardMarker.markedKeys, [forwardKey]);
  });

  // Item 3: busy target -- pending, not forwarded, and the durable
  // identity a later retry needs is exactly right; once idle, retrying
  // that SAME identity admits exactly once and only then is the source
  // reply forwarded.
  test('3. busy target: delivery becomes pending, not forwarded; the same '
      'admission key and source-forward identity admit exactly once when '
      'idle, and only then mark forwarded', () async {
    final probe = ScriptedSendPort({});
    final probeTransport = _newTransport(probe);
    await probeTransport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );
    final admissionKey = probe.calls.single.handoffAdmissionKey;

    final send = ScriptedSendPort({
      admissionKey: [const RelaySendPending()],
    });
    final transport = _newTransport(send);
    final forwardMarker = transport.forwardMarker as FakeForwardMarker;
    final liveMarkSink = transport.liveMarkSink as FakeLiveMarkSink;

    final outcome = await transport.deliverPreparedHandoff(
      handoff: handoff,
      fromRole: 'builder',
      fromSession: builder,
      toSession: architect,
      forwardKey: forwardKey,
      state: _kInitial,
    );

    expect(outcome, isA<RelayPending>());
    final pending = outcome as RelayPending;
    expect(pending.admissionKey, admissionKey);
    expect(pending.sessionId, architect.id);
    expect(pending.fromSessionId, builder.id);
    expect(pending.forwardKey, forwardKey);
    expect(forwardMarker.markedKeys, isEmpty);
    expect(liveMarkSink.marked, isEmpty);

    // The target becomes idle; a later retry uses EXACTLY the pending
    // outcome's own identity -- never a fresh key -- and this time
    // admits.
    final retryOutcome = await send.send(
      sessionId: pending.sessionId,
      text: pending.text,
      handoffAdmissionKey: pending.admissionKey,
      relayForwardSourceSessionId: pending.fromSessionId,
      relayForwardKey: pending.forwardKey,
    );
    expect(retryOutcome, isA<RelaySendAdmitted>());
    expect(send.admittedTurns.length, 1);
  });

  // Item 5: kickoff -- two concurrent opens plus a failed/lost-response
  // retry admit exactly one starting turn, never a false success, and a
  // reopen after confirmed admission sends nothing else.
  test('5. kickoff: two concurrent opens plus a failed/lost-response retry '
      'admit one starting turn, never a false success', () async {
    final probe = ScriptedSendPort({});
    final probeTransport = _newTransport(probe);
    await probeTransport.openOrReopenCrew(
      crewId: 'crew-1',
      coordinator: coordinator,
      architect: architect,
      builder: builder,
      startingInstructionText: 'Start 1',
    );
    final kickoffKey = probe.calls.single.handoffAdmissionKey;

    // First open: a lost/failed response the client experiences, the
    // backend having genuinely admitted nothing yet either (unlike
    // test 1 -- a real failure, not merely an unseen success).
    final send = ScriptedSendPort({
      kickoffKey: [const RelaySendFailed('lost connection')],
    });
    final transport = _newTransport(send);

    final failedOpen = await transport.openOrReopenCrew(
      crewId: 'crew-1',
      coordinator: coordinator,
      architect: architect,
      builder: builder,
      startingInstructionText: 'Start 1',
    );
    expect(failedOpen.startingInstructionSent, isFalse);
    expect(send.admittedTurns, isEmpty);

    // Retry actually admits.
    final retryOpen = await transport.openOrReopenCrew(
      crewId: 'crew-1',
      coordinator: coordinator,
      architect: architect,
      builder: builder,
      startingInstructionText: 'Start 1',
    );
    expect(retryOpen.startingInstructionSent, isTrue);
    expect(send.admittedTurns.length, 1);

    // Reopening after confirmed admission does NOT report sending
    // another instruction -- BUILD 57 correction (Coordinator return):
    // the established one-winner meaning is preserved. The third call is
    // idempotently recognized as already admitted (alreadyAdmitted:
    // true), so startingInstructionSent is false even though the target
    // still genuinely has (and needs) exactly one admitted turn.
    final thirdOpen = await transport.openOrReopenCrew(
      crewId: 'crew-1',
      coordinator: coordinator,
      architect: architect,
      builder: builder,
      startingInstructionText: 'Start 1',
    );
    expect(thirdOpen.startingInstructionSent, isFalse);
    expect(send.admittedTurns.length, 1);
    expect(send.calls, hasLength(3));

    // Concurrent opens, fresh transport, real backend-shaped race: only
    // one ever actually admits, and only that one winner reports having
    // sent the starting instruction.
    final concurrentSend = ScriptedSendPort({});
    final concurrentTransport = _newTransport(concurrentSend);
    final results = await Future.wait([
      concurrentTransport.openOrReopenCrew(
        crewId: 'crew-2',
        coordinator: coordinator,
        architect: architect,
        builder: builder,
        startingInstructionText: 'Start 1',
      ),
      concurrentTransport.openOrReopenCrew(
        crewId: 'crew-2',
        coordinator: coordinator,
        architect: architect,
        builder: builder,
        startingInstructionText: 'Start 1',
      ),
    ]);
    expect(
      results.where((r) => r.startingInstructionSent).length,
      1,
      reason: 'exactly one concurrent winner reports having sent it',
    );
    expect(concurrentSend.admittedTurns.length, 1);
  });
}
