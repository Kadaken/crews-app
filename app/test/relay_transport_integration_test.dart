// BUILD 52 (corrected): the 13-behavior integration oracle for the
// unified Relay transport. Drives the real, public
// RelayTransport/evaluateRelayAutopilotTransition API with fake adapters
// -- no live bridge, no real agents, no sleeps, no desktop input tools.
// Every fake records real calls/state so behavior is proven by value and
// effect, never by source substring.
//
// BUILD 52 correction (Coordinator decision, 2026-09-17): a Complete N
// handoff is deliverable, not a stop signal by itself -- the honest round
// trip is Architect Start N -> Builder, then Builder Complete N ->
// Architect, never a substituted Start N+1 for the return leg.
import 'package:crews_app/main.dart'
    show
        RelayAutopilotState,
        RelayRoundEventKind,
        RelayRoundRejectReason,
        kInitialRelayRoundState;
import 'package:crews_app/relay_transport.dart';
import 'package:flutter_test/flutter_test.dart';

class SentCall {
  SentCall(this.sessionId, this.text, [this.handoffAdmissionKey = '']);
  final String sessionId;
  final String text;
  final String handoffAdmissionKey;
}

class FakeSendPort implements RelaySendPort {
  final List<SentCall> calls = [];

  @override
  Future<RelaySendOutcome> send({
    required String sessionId,
    required String text,
    String handoffAdmissionKey = '',
    String relayForwardSourceSessionId = '',
    String relayForwardKey = '',
  }) async {
    calls.add(SentCall(sessionId, text, handoffAdmissionKey));
    return const RelaySendAdmitted();
  }
}

/// BUILD 53: models the real backend's idempotent admission semantics
/// (admit_relay_handoff()) for a unit-level proof that a retried
/// admission key never starts a second real turn. [calls] records EVERY
/// invocation (what a caller/retry actually did); [admittedTurns] counts
/// only distinct, never-seen-before keys -- the real "how many turns did
/// the backend actually start" fact.
class FakeIdempotentSendPort implements RelaySendPort {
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
    if (handoffAdmissionKey.isEmpty) return const RelaySendAdmitted();
    // BUILD 57 correction: the real backend's already_admitted truth --
    // false for the one fresh key, true for every later call with the
    // SAME key (the idempotent duplicate response).
    final alreadyAdmitted = admittedTurns.contains(handoffAdmissionKey);
    admittedTurns.add(handoffAdmissionKey);
    return RelaySendAdmitted(alreadyAdmitted: alreadyAdmitted);
  }
}

class FakeFileWriter implements RelayFileWriter {
  final List<String> writtenText = [];
  var writeCount = 0;

  @override
  Future<String> writeRelayLog({
    required String fromRole,
    required int number,
    required String text,
  }) async {
    writeCount++;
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
  final Set<String> _claimed = {};
  // Records every identifier actually passed, so a test can assert the
  // real one -- not just that SOME claim happened.
  final List<String> receivedIdentifiers = [];

  @override
  Future<bool> tryClaimStart(String architectSessionId) async {
    receivedIdentifiers.add(architectSessionId);
    // Synchronous check-and-set before any await -- Dart's single-threaded
    // event loop makes this atomic against a "concurrent" Future.wait of
    // two calls, the same way the real durable claim endpoint must be
    // (proven separately, against the real backend, in
    // tests/test_relay_start_claim.py).
    if (_claimed.contains(architectSessionId)) return false;
    _claimed.add(architectSessionId);
    return true;
  }
}

class FakeInputSnapshot implements RelayInputSnapshot {
  final Map<String, String> ownerTextBySession = {};

  @override
  String? realOwnerText(String sessionId) => ownerTextBySession[sessionId];
}

class FakeWorkingState implements RelayWorkingState {
  var working = false;

  @override
  bool isAnyRoleWorking() => working;
}

/// A send port that throws on its first N calls, then succeeds -- used
/// only to prove BUILD 53's throw-safety: a `Complete N` delivery that
/// fails mid-flight must leave the round open for one safe retry.
class FlakySendPort implements RelaySendPort {
  FlakySendPort(this.failuresBeforeSuccess);
  int failuresBeforeSuccess;
  final List<SentCall> calls = [];

  @override
  Future<RelaySendOutcome> send({
    required String sessionId,
    required String text,
    String handoffAdmissionKey = '',
    String relayForwardSourceSessionId = '',
    String relayForwardKey = '',
  }) async {
    if (failuresBeforeSuccess > 0) {
      failuresBeforeSuccess--;
      throw StateError('simulated send failure');
    }
    calls.add(SentCall(sessionId, text));
    return const RelaySendAdmitted();
  }
}

class FakeClock implements RelayClock {
  FakeClock(this._now);
  DateTime _now;
  void advance(Duration d) => _now = _now.add(d);

  @override
  DateTime now() => _now;
}

RelayTransport _newTransport({
  RelaySendPort? send,
  FakeFileWriter? fileWriter,
  FakeForwardMarker? forwardMarker,
  FakeLiveMarkSink? liveMarkSink,
  FakeClaimStore? claimStore,
  FakeInputSnapshot? inputSnapshot,
  FakeWorkingState? workingState,
  FakeClock? clock,
}) {
  return RelayTransport(
    send: send ?? FakeSendPort(),
    fileWriter: fileWriter ?? FakeFileWriter(),
    forwardMarker: forwardMarker ?? FakeForwardMarker(),
    liveMarkSink: liveMarkSink ?? FakeLiveMarkSink(),
    claimStore: claimStore ?? FakeClaimStore(),
    inputSnapshot: inputSnapshot ?? FakeInputSnapshot(),
    workingState: workingState ?? FakeWorkingState(),
    clock: clock ?? FakeClock(DateTime(2026, 1, 1)),
  );
}

const architect = (id: 'architect-1');
const builder = (id: 'builder-1');
const coordinator = (id: 'coordinator-1');
const _kInitial = (architectLastRound: null, builderLastRound: null);

void main() {
  // 1. opening/reopening preserves session ids, no duplicate session.
  //
  // BUILD 57 correction: openOrReopenCrew() no longer gates on a separate
  // pre-send RelayClaimStore -- the SAME atomic keyed-turn admission
  // every other Relay handoff uses is now the sole authority, so this
  // (and the two tests below) use FakeIdempotentSendPort, which models
  // that real backend duplicate-key behavior, not a bare FakeSendPort
  // that would (correctly, for what it models) admit every call.
  test(
    '1. opening/reopening preserves the same session ids and starts no duplicate session',
    () async {
      final send = FakeIdempotentSendPort();
      final transport = _newTransport(send: send);

      final first = await transport.openOrReopenCrew(
        crewId: 'crew-1',
        coordinator: coordinator,
        architect: architect,
        builder: builder,
        startingInstructionText: 'Start 1',
      );
      final second = await transport.openOrReopenCrew(
        crewId: 'crew-1',
        coordinator: coordinator,
        architect: architect,
        builder: builder,
        startingInstructionText: 'Start 1',
      );

      expect(first.architect.id, architect.id);
      expect(first.builder.id, builder.id);
      expect(first.coordinator.id, coordinator.id);
      expect(second.architect.id, architect.id);
      expect(second.builder.id, builder.id);
      expect(second.coordinator.id, coordinator.id);
      // BUILD 57 correction (Coordinator return, 2026-09-17): the
      // established one-winner meaning is preserved -- only the fresh
      // first open reports having sent it; the second (idempotent
      // duplicate, via the same key) reports false, even though the
      // target correctly still has (and needs) exactly one admitted
      // turn.
      expect(first.startingInstructionSent, isTrue);
      expect(second.startingInstructionSent, isFalse);
      expect(send.admittedTurns.length, 1);
    },
  );

  // 2. starting instructions sent once ever, including two concurrent claims.
  test(
    '2. starting instructions are sent once ever, including two concurrent claims',
    () async {
      final send = FakeIdempotentSendPort();
      final transport = _newTransport(send: send);

      final results = await Future.wait([
        transport.openOrReopenCrew(
          crewId: 'crew-2',
          coordinator: coordinator,
          architect: architect,
          builder: builder,
          startingInstructionText: 'Start 1',
        ),
        transport.openOrReopenCrew(
          crewId: 'crew-2',
          coordinator: coordinator,
          architect: architect,
          builder: builder,
          startingInstructionText: 'Start 1',
        ),
      ]);

      // BUILD 57 correction: exactly one concurrent caller is the fresh
      // winner and reports having sent it; the other's idempotent
      // duplicate reports false -- both facts the established contract
      // requires, restored after the earlier regression.
      final winners = results.where((r) => r.startingInstructionSent).length;
      expect(
        winners,
        1,
        reason: 'exactly one concurrent claim reports having sent it',
      );
      expect(
        send.admittedTurns.length,
        1,
        reason: 'exactly one turn actually admitted',
      );
    },
  );

  // Architect return (2026-09-17): openOrReopenCrew() used to pass its own
  // arbitrary crewId to the claim store. BUILD 57 correction: there is no
  // claim store call left to key -- the stable admission key threaded to
  // send.send() is what must be keyed on the Architect session id, never
  // the arbitrary crewId.
  test(
    'the starting instruction is keyed on the Architect session id, never the arbitrary crewId',
    () async {
      final send = FakeIdempotentSendPort();
      final transport = _newTransport(send: send);

      await transport.openOrReopenCrew(
        crewId: 'crew-completely-unrelated-identifier-999',
        coordinator: coordinator,
        architect: architect,
        builder: builder,
        startingInstructionText: 'Start 1',
      );

      expect(send.calls, hasLength(1));
      expect(send.calls.single.handoffAdmissionKey, isNotEmpty);
      expect(
        send.calls.single.handoffAdmissionKey,
        isNot(contains('crew-completely-unrelated-identifier-999')),
      );
      expect(send.calls.single.handoffAdmissionKey, contains(architect.id));
    },
  );

  // 3+4+5: honest round trip, both directions, real send port, no key
  // emulation. Complete N is deliverable (BUILD 52 correction), not a
  // stop signal.
  test(
    '3/4/5. a valid Architect Start N reaches only Builder\'s session, and a valid Builder Complete N returns only to Architect\'s, via the real send port',
    () async {
      final send = FakeSendPort();
      final transport = _newTransport(send: send);

      final toBuilder = await transport.deliverAgentHandoff(
        replyContent: 'Start 1\n\nTo Builder:\ndo the thing\n',
        fromRole: 'architect',
        fromSession: architect,
        toSession: builder,
        forwardKey: 'architect-1:msg-1',
        state: _kInitial,
      );
      expect(toBuilder, isA<RelayDelivered>());
      expect(send.calls, hasLength(1));
      expect(send.calls.single.sessionId, builder.id);
      expect(send.calls.single.sessionId, isNot(architect.id));

      final state1 = (toBuilder as RelayDelivered).state;
      final toArchitect = await transport.deliverAgentHandoff(
        replyContent: 'Complete 1\n\nTo Architect:\ndone, reviewed\n',
        fromRole: 'builder',
        fromSession: builder,
        toSession: architect,
        forwardKey: 'builder-1:msg-2',
        state: state1,
      );
      expect(toArchitect, isA<RelayDelivered>());
      expect(send.calls, hasLength(2));
      expect(send.calls.last.sessionId, architect.id);
      expect(send.calls.every((c) => c.sessionId != coordinator.id), isTrue);
    },
  );

  // 6. every agent-to-agent handoff writes the full payload through the
  // private file boundary and sends only the one-line pointer.
  test(
    '6. agent-to-agent handoffs write the full payload to the private file and send only the pointer',
    () async {
      final send = FakeSendPort();
      final fileWriter = FakeFileWriter();
      final transport = _newTransport(send: send, fileWriter: fileWriter);

      const longBody =
          'line one of the real handoff\n\nfull technical detail '
          'that must never appear directly in the partner session, only '
          'referenced by file.';
      final outcome = await transport.deliverAgentHandoff(
        replyContent: 'Start 1\n\nTo Builder:\n$longBody\n',
        fromRole: 'architect',
        fromSession: architect,
        toSession: builder,
        forwardKey: 'architect-1:msg-1',
        state: _kInitial,
      );

      expect(outcome, isA<RelayDelivered>());
      final delivered = outcome as RelayDelivered;
      expect(fileWriter.writeCount, 1);
      expect(fileWriter.writtenText.single, contains(longBody));
      expect(delivered.filePath, isNotNull);
      expect(delivered.sentText, isNot(contains('full technical detail')));
      expect(delivered.sentText, contains(delivered.filePath!));
      expect(send.calls.single.text, isNot(contains('full technical detail')));
    },
  );

  // 7/8: control-text 400/401 threshold.
  test(
    '7. non-agent control text of exactly 400 characters remains inline',
    () async {
      final send = FakeSendPort();
      final fileWriter = FakeFileWriter();
      final transport = _newTransport(send: send, fileWriter: fileWriter);
      final text = 'x' * 400;

      final outcome = await transport.deliverControlText(
        text: text,
        toSession: architect,
        state: _kInitial,
        controlRound: 1,
      );

      expect(outcome, isA<RelayDelivered>());
      expect((outcome as RelayDelivered).filePath, isNull);
      expect(send.calls.single.text, text);
      expect(fileWriter.writeCount, 0);
    },
  );

  test(
    '8. non-agent control text of 401 characters becomes a private file plus one-line pointer',
    () async {
      final send = FakeSendPort();
      final fileWriter = FakeFileWriter();
      final transport = _newTransport(send: send, fileWriter: fileWriter);
      final text = 'x' * 401;

      final outcome = await transport.deliverControlText(
        text: text,
        toSession: architect,
        state: _kInitial,
        controlRound: 1,
      );

      expect(outcome, isA<RelayDelivered>());
      final delivered = outcome as RelayDelivered;
      expect(delivered.filePath, isNotNull);
      expect(fileWriter.writeCount, 1);
      expect(fileWriter.writtenText.single, text);
      expect(send.calls.single.text, isNot(text));
      expect(send.calls.single.text, contains(delivered.filePath!));
    },
  );

  // 9. real owner text blocks delivery and remains unchanged.
  test(
    '9. real owner text in the target composer blocks delivery and is left byte-for-byte untouched',
    () async {
      final send = FakeSendPort();
      final inputSnapshot = FakeInputSnapshot();
      inputSnapshot.ownerTextBySession[builder.id] =
          'the owner is mid-sentence';
      final transport = _newTransport(send: send, inputSnapshot: inputSnapshot);

      final outcome = await transport.deliverAgentHandoff(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        fromRole: 'architect',
        fromSession: architect,
        toSession: builder,
        forwardKey: 'architect-1:msg-1',
        state: _kInitial,
      );

      expect(outcome, isA<RelayBlocked>());
      expect(send.calls, isEmpty);
      expect(
        inputSnapshot.ownerTextBySession[builder.id],
        'the owner is mid-sentence',
        reason: 'the real text must be left exactly as staged',
      );
    },
  );

  // 10. a grey suggestion is presentation only and never counts as text.
  test(
    '10. a grey suggestion does not block delivery because it is not controller text',
    () async {
      final send = FakeSendPort();
      final inputSnapshot = FakeInputSnapshot();
      // A grey suggestion is never written into realOwnerText -- proven by
      // simply never populating it, the same as production's contract:
      // realOwnerText only ever returns REAL controller text.
      final transport = _newTransport(send: send, inputSnapshot: inputSnapshot);

      final outcome = await transport.deliverAgentHandoff(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        fromRole: 'architect',
        fromSession: architect,
        toSession: builder,
        forwardKey: 'architect-1:msg-1',
        state: _kInitial,
      );

      expect(outcome, isA<RelayDelivered>());
      expect(send.calls, hasLength(1));
    },
  );

  // 11. a transport-owned unsent delivery is retried/completed exactly
  // once and its idempotency key prevents duplication.
  test(
    '11. a transport-owned unsent delivery is completed exactly once via its idempotency key',
    () async {
      final send = FakeSendPort();
      final transport = _newTransport(send: send);
      const pending = (
        idempotencyKey: 'pending-1',
        sessionId: 'architect-1',
        text: 'the message that failed before it was confirmed sent',
      );

      final first = await transport.completePendingDelivery(pending, _kInitial);
      final second = await transport.completePendingDelivery(
        pending,
        _kInitial,
      );

      expect(first, isA<RelayDelivered>());
      expect(second, isA<RelayBlocked>());
      expect(
        (second as RelayBlocked).reason,
        RelayBlockReason.alreadyDelivered,
      );
      expect(send.calls, hasLength(1));
    },
  );

  // 12. unanswered handoff nudges at 10 minutes, alarms at 20, resets on answer.
  test(
    '12. an unanswered carried handoff nudges once at 10 minutes and alarms once at 20, resetting when answered',
    () {
      final clock = FakeClock(DateTime(2026, 1, 1, 12, 0));
      var state = kInitialRelayAlarmState;
      final handoffSentAt = clock.now();

      var result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: false,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.none);
      state = result.state;

      clock.advance(const Duration(minutes: 10));
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: false,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.nudge);
      state = result.state;

      // Same tick again must not re-fire the nudge.
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: false,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.none);
      state = result.state;

      clock.advance(const Duration(minutes: 10));
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: false,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.unansweredAlarm);
      state = result.state;

      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: false,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: state,
      );
      expect(
        result.action,
        RelayAlarmAction.none,
        reason: 'the unanswered alarm must not repeat every tick',
      );

      // An answer arrives -- resets so a NEW unanswered stretch can fire again.
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: handoffSentAt,
        answered: true,
        lastCrewActivity: clock.now(),
        anyRoleWorking: false,
        state: result.state,
      );
      expect(result.state.nudgeSent, isFalse);
      expect(result.state.unansweredAlarmSent, isFalse);
    },
  );

  // 13. 20 minutes of whole-crew inactivity with nobody working alarms
  // once; active work/fresh activity suppresses it.
  test(
    '13. twenty minutes of whole-crew inactivity with nobody working alarms once; active work suppresses it',
    () {
      final clock = FakeClock(DateTime(2026, 1, 1, 9, 0));
      final lastActivity = clock.now();
      var state = kInitialRelayAlarmState;

      clock.advance(const Duration(minutes: 20));
      var result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: null,
        answered: true,
        lastCrewActivity: lastActivity,
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.crewStallAlarm);
      state = result.state;

      // Does not repeat every tick.
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: null,
        answered: true,
        lastCrewActivity: lastActivity,
        anyRoleWorking: false,
        state: state,
      );
      expect(result.action, RelayAlarmAction.none);

      // Active work suppresses/resets it.
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: null,
        answered: true,
        lastCrewActivity: lastActivity,
        anyRoleWorking: true,
        state: result.state,
      );
      expect(result.state.crewStallAlarmSent, isFalse);

      // Fresh activity also resets it, independent of work state.
      clock.advance(const Duration(minutes: 25));
      result = evaluateRelayAlarms(
        now: clock.now(),
        handoffSentAt: null,
        answered: true,
        lastCrewActivity: clock.now(), // fresh activity just happened
        anyRoleWorking: false,
        state: kInitialRelayAlarmState,
      );
      expect(result.action, RelayAlarmAction.none);
    },
  );

  // Honest round trip, repeated 50 times with varied deterministic event
  // order: Architect Start N delivered to Builder, Builder Complete N
  // delivered back to Architect, exact one-line file pointer once each
  // way, no substitution of Start N+1 for the return.
  test(
    'round trip (Architect Start N -> Builder, Builder Complete N -> Architect) repeated 50 times with varied event order',
    () async {
      for (var i = 0; i < 50; i++) {
        final send = FakeSendPort();
        final fileWriter = FakeFileWriter();
        final inputSnapshot = FakeInputSnapshot();
        final transport = _newTransport(
          send: send,
          fileWriter: fileWriter,
          inputSnapshot: inputSnapshot,
        );
        RelayAutopilotState state = _kInitial;
        final round = i + 1;

        // Vary the order: odd iterations populate and clear a real owner-text
        // entry around delivery before the real gate check runs -- both
        // orderings must converge on the same real outcome (delivered).
        if (i.isOdd) {
          inputSnapshot.ownerTextBySession[builder.id] = 'typing...';
          inputSnapshot.ownerTextBySession.remove(builder.id);
        }

        final toBuilder = await transport.deliverAgentHandoff(
          replyContent: 'Start $round\n\nTo Builder:\nround $round work\n',
          fromRole: 'architect',
          fromSession: architect,
          toSession: builder,
          forwardKey: 'architect-round-$round',
          state: state,
        );
        expect(toBuilder, isA<RelayDelivered>(), reason: 'iteration $i');
        final deliveredToBuilder = toBuilder as RelayDelivered;
        state = deliveredToBuilder.state;
        expect(send.calls.last.sessionId, builder.id, reason: 'iteration $i');
        expect(
          deliveredToBuilder.filePath,
          isNotNull,
          reason: 'iteration $i: exact file pointer once to Builder',
        );

        // Vary again: even iterations exercise the owner-text cycle on the
        // return leg instead.
        if (i.isEven) {
          inputSnapshot.ownerTextBySession[architect.id] = 'typing...';
          inputSnapshot.ownerTextBySession.remove(architect.id);
        }

        final toArchitect = await transport.deliverAgentHandoff(
          replyContent:
              'Complete $round\n\nTo Architect:\nreply for round $round\n',
          fromRole: 'builder',
          fromSession: builder,
          toSession: architect,
          forwardKey: 'builder-round-$round',
          state: state,
        );
        expect(toArchitect, isA<RelayDelivered>(), reason: 'iteration $i');
        final deliveredToArchitect = toArchitect as RelayDelivered;
        state = deliveredToArchitect.state;
        expect(send.calls.last.sessionId, architect.id, reason: 'iteration $i');
        expect(
          deliveredToArchitect.filePath,
          isNotNull,
          reason: 'iteration $i: exact file pointer once to Architect',
        );
        expect(
          send.calls.last.text,
          startsWith('Complete $round'),
          reason:
              'iteration $i: the return leg must be the real Complete N, '
              'never a substituted Start N+1',
        );

        expect(fileWriter.writeCount, 2, reason: 'iteration $i');
        expect(send.calls, hasLength(2), reason: 'iteration $i');
      }
    },
  );

  // BUILD 53: one-open-round handshake, wired through the real transport.
  group('deliverRoundHandoff (BUILD 53 one-open-round)', () {
    const startHandoff = (
      kind: 'start',
      number: 1,
      toOther: 'begin the work',
      toUser: '',
    );
    const startHandoff2 = (
      kind: 'start',
      number: 2,
      toOther: 'begin round two',
      toUser: '',
    );
    const completeHandoff = (
      kind: 'complete',
      number: 1,
      toOther: 'done, here is what changed',
      toUser: '',
    );

    test(
      'an accepted Start actually delivers to the Builder, exactly once',
      () async {
        final send = FakeSendPort();
        final transport = _newTransport(send: send);

        final outcome = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.start,
          role: 'architect',
          number: 1,
          roundState: kInitialRelayRoundState,
          handoff: startHandoff,
          fromSession: architect,
          toSession: builder,
          forwardKey: 'k-start-1',
        );

        expect(outcome, isA<RelayRoundHandoffSent>());
        expect((outcome as RelayRoundHandoffSent).state, (
          openRound: 1,
          lastClosedRound: null,
        ));
        expect(send.calls, hasLength(1));
        expect(send.calls.single.sessionId, builder.id);
        expect(send.calls.single.handoffAdmissionKey, isNotEmpty);
      },
    );

    test(
      'a rejected Start (round already open) sends nothing at all',
      () async {
        final send = FakeSendPort();
        final transport = _newTransport(send: send);
        const open1 = (openRound: 1, lastClosedRound: null);

        final outcome = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.start,
          role: 'architect',
          number: 2,
          roundState: open1,
          handoff: startHandoff2,
          fromSession: architect,
          toSession: builder,
          forwardKey: 'k-start-2',
        );

        expect(outcome, isA<RelayRoundHandoffRejected>());
        final rejected = outcome as RelayRoundHandoffRejected;
        expect(rejected.reason, RelayRoundRejectReason.roundAlreadyOpen);
        expect(rejected.message, isNotEmpty);
        expect(rejected.state, open1);
        expect(send.calls, isEmpty);
      },
    );

    test(
      'an accepted Complete delivers to the Architect and closes the round',
      () async {
        final send = FakeSendPort();
        final transport = _newTransport(send: send);
        const open1 = (openRound: 1, lastClosedRound: null);

        final outcome = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.complete,
          role: 'builder',
          number: 1,
          roundState: open1,
          handoff: completeHandoff,
          fromSession: builder,
          toSession: architect,
          forwardKey: 'k-complete-1',
        );

        expect(outcome, isA<RelayRoundHandoffSent>());
        final sent = outcome as RelayRoundHandoffSent;
        expect(sent.state, (openRound: null, lastClosedRound: 1));
        expect(send.calls, hasLength(1));
        expect(send.calls.single.sessionId, architect.id);
      },
    );

    test(
      'the gate and the delivered handoff cannot disagree on kind or number',
      () async {
        // BUILD 53 correction: `role` is now the ONE role input --
        // deliverRoundHandoff has no separate fromRole parameter for it to
        // disagree with, so a role mismatch is structurally impossible,
        // not merely checked at runtime. kind/number still arrive as two
        // separate inputs (the gate's own [kind]/[number], and the parsed
        // [handoff]'s own kind/number) precisely because auditClose/
        // overtakenClose have no handoff at all -- so those two ARE
        // validated against each other here, before any effect.
        final send = FakeSendPort();
        final fileWriter = FakeFileWriter();
        final forwardMarker = FakeForwardMarker();
        final transport = _newTransport(
          send: send,
          fileWriter: fileWriter,
          forwardMarker: forwardMarker,
        );
        const open1 = (openRound: 1, lastClosedRound: null);

        // Mismatched kind: gate says complete, handoff says start.
        await expectLater(
          transport.deliverRoundHandoff(
            kind: RelayRoundEventKind.complete,
            role: 'builder',
            number: 1,
            roundState: open1,
            handoff: startHandoff,
            fromSession: builder,
            toSession: architect,
            forwardKey: 'k-mismatch-kind',
          ),
          throwsArgumentError,
        );

        // Mismatched number: gate says 2, handoff says 1.
        await expectLater(
          transport.deliverRoundHandoff(
            kind: RelayRoundEventKind.complete,
            role: 'builder',
            number: 2,
            roundState: open1,
            handoff: completeHandoff,
            fromSession: builder,
            toSession: architect,
            forwardKey: 'k-mismatch-number',
          ),
          throwsArgumentError,
        );

        // No mismatch triggered any write, mark, or send.
        expect(fileWriter.writeCount, 0);
        expect(forwardMarker.markedKeys, isEmpty);
        expect(send.calls, isEmpty);
      },
    );

    test(
      'a Complete delivery that throws leaves the round open for one safe retry',
      () async {
        final send = FlakySendPort(1);
        final transport = _newTransport(send: send);
        const open1 = (openRound: 1, lastClosedRound: null);

        await expectLater(
          transport.deliverRoundHandoff(
            kind: RelayRoundEventKind.complete,
            role: 'builder',
            number: 1,
            roundState: open1,
            handoff: completeHandoff,
            fromSession: builder,
            toSession: architect,
            forwardKey: 'k-complete-1',
          ),
          throwsA(isA<StateError>()),
        );
        // The caller never received a new state from that failed call, so
        // its own stored round state is still `open1` -- exactly what a
        // real retry would reuse.
        expect(send.calls, isEmpty);

        final retry = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.complete,
          role: 'builder',
          number: 1,
          roundState: open1,
          handoff: completeHandoff,
          fromSession: builder,
          toSession: architect,
          forwardKey: 'k-complete-1',
        );

        expect(retry, isA<RelayRoundHandoffSent>());
        expect((retry as RelayRoundHandoffSent).state, (
          openRound: null,
          lastClosedRound: 1,
        ));
        expect(send.calls, hasLength(1), reason: 'exactly one real send');
      },
    );

    test('the same admission key is reused across a retry, and the backend '
        'starts exactly one real turn for it', () async {
      final send = FakeIdempotentSendPort();
      final transport = _newTransport(send: send);
      const open1 = (openRound: 1, lastClosedRound: null);

      await transport.deliverRoundHandoff(
        kind: RelayRoundEventKind.complete,
        role: 'builder',
        number: 1,
        roundState: open1,
        handoff: completeHandoff,
        fromSession: builder,
        toSession: architect,
        forwardKey: 'k-complete-retry',
      );
      // A caller retries the whole handoff (e.g. its own forward-mark
      // write failed after admission) with the identical inputs.
      await transport.deliverRoundHandoff(
        kind: RelayRoundEventKind.complete,
        role: 'builder',
        number: 1,
        roundState: open1,
        handoff: completeHandoff,
        fromSession: builder,
        toSession: architect,
        forwardKey: 'k-complete-retry',
      );

      expect(send.calls, hasLength(2), reason: 'two real requests');
      expect(
        send.admittedTurns,
        hasLength(1),
        reason: 'the backend admits exactly one real turn for this key',
      );
      expect(
        send.calls[0].handoffAdmissionKey,
        send.calls[1].handoffAdmissionKey,
        reason: 'the identical handoff must reuse the identical key',
      );
    });

    test(
      'an explicit audit self-close records N closed with no send at all',
      () async {
        final send = FakeSendPort();
        final transport = _newTransport(send: send);
        const closed2 = (openRound: null, lastClosedRound: 2);

        final outcome = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.auditClose,
          role: 'architect',
          number: 3,
          roundState: closed2,
          account: 'audited, nothing further needed',
        );

        expect(outcome, isA<RelayRoundHandoffClosed>());
        expect((outcome as RelayRoundHandoffClosed).state, (
          openRound: null,
          lastClosedRound: 3,
        ));
        expect(send.calls, isEmpty);
      },
    );

    test(
      'an audit self-close cannot consume an open Builder round -- no send',
      () async {
        final send = FakeSendPort();
        final transport = _newTransport(send: send);
        const open3 = (openRound: 3, lastClosedRound: null);

        final outcome = await transport.deliverRoundHandoff(
          kind: RelayRoundEventKind.auditClose,
          role: 'architect',
          number: 3,
          roundState: open3,
          account: 'trying to consume the open round',
        );

        expect(outcome, isA<RelayRoundHandoffRejected>());
        expect(
          (outcome as RelayRoundHandoffRejected).reason,
          RelayRoundRejectReason.roundAlreadyOpen,
        );
        expect(send.calls, isEmpty);
      },
    );
  });
}
