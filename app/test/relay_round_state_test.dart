// BUILD 53: pure one-open-round handshake tests, against
// evaluateRelayRoundEvent()/RelayRoundState from lib/logic.dart. No
// transport, no UI, no I/O -- just the round-open/round-close contract.
import 'package:crews_app/main.dart'
    show
        RelayRoundDecision,
        RelayRoundEventKind,
        RelayRoundRejectReason,
        RelayRoundState,
        evaluateRelayRoundEvent,
        kInitialRelayRoundState,
        relayHandoffAdmissionKey;
import 'package:flutter_test/flutter_test.dart';

RelayRoundDecision _start(
  int number,
  RelayRoundState state, {
  String role = 'architect',
}) => evaluateRelayRoundEvent(
  kind: RelayRoundEventKind.start,
  role: role,
  number: number,
  state: state,
);

RelayRoundDecision _complete(
  int number,
  RelayRoundState state, {
  String role = 'builder',
}) => evaluateRelayRoundEvent(
  kind: RelayRoundEventKind.complete,
  role: role,
  number: number,
  state: state,
);

RelayRoundDecision _auditClose(
  int number,
  RelayRoundState state, {
  String account = 'audit only, nothing else needed',
}) => evaluateRelayRoundEvent(
  kind: RelayRoundEventKind.auditClose,
  role: 'architect',
  number: number,
  state: state,
  account: account,
);

RelayRoundDecision _overtakenClose(
  int number,
  RelayRoundState state, {
  String account = 'half done: X finished, Y not started',
}) => evaluateRelayRoundEvent(
  kind: RelayRoundEventKind.overtakenClose,
  role: 'architect',
  number: number,
  state: state,
  account: account,
);

void main() {
  test('1. Start 1 opens round 1 from the initial state', () {
    final decision = _start(1, kInitialRelayRoundState);
    expect(decision.rejected, isFalse);
    expect(decision.state, (openRound: 1, lastClosedRound: null));
  });

  test('2. another Start 1 while 1 is open is rejected, state unchanged', () {
    const open1 = (openRound: 1, lastClosedRound: null);
    final decision = _start(1, open1);
    expect(decision.rejected, isTrue);
    expect(decision.reason, RelayRoundRejectReason.roundAlreadyOpen);
    expect(decision.message, isNotEmpty);
    expect(decision.state, open1);
  });

  test('3. Start 2 while 1 is open is also rejected, state unchanged', () {
    const open1 = (openRound: 1, lastClosedRound: null);
    final decision = _start(2, open1);
    expect(decision.rejected, isTrue);
    expect(decision.reason, RelayRoundRejectReason.roundAlreadyOpen);
    expect(decision.state, open1);
  });

  test('4. Complete 2 while 1 is open is rejected, state unchanged', () {
    const open1 = (openRound: 1, lastClosedRound: null);
    final decision = _complete(2, open1);
    expect(decision.rejected, isTrue);
    expect(decision.reason, RelayRoundRejectReason.wrongOpenRound);
    expect(decision.state, open1);
  });

  test('5. Builder Complete 1 closes round 1 exactly', () {
    const open1 = (openRound: 1, lastClosedRound: null);
    final decision = _complete(1, open1);
    expect(decision.rejected, isFalse);
    expect(decision.state, (openRound: null, lastClosedRound: 1));
  });

  test('6. Start 2 opens normally only after round 1 has closed', () {
    const closed1 = (openRound: null, lastClosedRound: 1);
    final decision = _start(2, closed1);
    expect(decision.rejected, isFalse);
    expect(decision.state, (openRound: 2, lastClosedRound: 1));
  });

  test('7. a Complete with no open round is rejected', () {
    final decision = _complete(5, kInitialRelayRoundState);
    expect(decision.rejected, isTrue);
    expect(decision.reason, RelayRoundRejectReason.noOpenRound);
    expect(decision.state, kInitialRelayRoundState);
  });

  test('8. same/older rounds remain rejected after closure', () {
    const closed3 = (openRound: null, lastClosedRound: 3);
    final sameStart = _start(3, closed3);
    expect(sameStart.rejected, isTrue);
    expect(sameStart.reason, RelayRoundRejectReason.staleOrRepeatedRound);
    final olderStart = _start(2, closed3);
    expect(olderStart.rejected, isTrue);
    expect(olderStart.reason, RelayRoundRejectReason.staleOrRepeatedRound);
    // A Complete for an already-closed round has no open round to match.
    final staleComplete = _complete(3, closed3);
    expect(staleComplete.rejected, isTrue);
    expect(staleComplete.reason, RelayRoundRejectReason.noOpenRound);
  });

  test('9. role-wrong Start/Complete events are rejected', () {
    final wrongStart = _start(1, kInitialRelayRoundState, role: 'builder');
    expect(wrongStart.rejected, isTrue);
    expect(wrongStart.reason, RelayRoundRejectReason.roleWrong);
    expect(wrongStart.state, kInitialRelayRoundState);

    const open1 = (openRound: 1, lastClosedRound: null);
    final wrongComplete = _complete(1, open1, role: 'architect');
    expect(wrongComplete.rejected, isTrue);
    expect(wrongComplete.reason, RelayRoundRejectReason.roleWrong);
    expect(wrongComplete.state, open1);
  });

  // BUILD 53 correction (Architect return, 2026-09-17): an audit close is
  // a STANDALONE Architect result, never a way to consume an open Builder
  // round -- it requires openRound == null, exactly the opposite of what
  // this test asserted before the correction (green but wrong: it let an
  // audit close consume an open round, the exact bug the crew rule
  // forbids).
  test(
    '10. a standalone audit self-close closes N when no Builder round is open',
    () {
      const closed2 = (openRound: null, lastClosedRound: 2);
      final closed = _auditClose(3, closed2);
      expect(closed.rejected, isFalse);
      expect(closed.state, (openRound: null, lastClosedRound: 3));
    },
  );

  test('10b. an audit close cannot consume an open Builder round', () {
    const open3 = (openRound: 3, lastClosedRound: null);
    final rejected = _auditClose(3, open3);
    expect(rejected.rejected, isTrue);
    expect(rejected.reason, RelayRoundRejectReason.roundAlreadyOpen);
    expect(rejected.state, open3);
  });

  test('10c. a stale or repeated audit N rejects', () {
    const closed3 = (openRound: null, lastClosedRound: 3);
    final same = _auditClose(3, closed3);
    expect(same.rejected, isTrue);
    expect(same.reason, RelayRoundRejectReason.staleOrRepeatedRound);
    expect(same.state, closed3);

    final older = _auditClose(2, closed3);
    expect(older.rejected, isTrue);
    expect(older.reason, RelayRoundRejectReason.staleOrRepeatedRound);
  });

  test('10d. a blank audit account rejects even when otherwise valid', () {
    const closed2 = (openRound: null, lastClosedRound: 2);
    final blankAccount = _auditClose(3, closed2, account: '   ');
    expect(blankAccount.rejected, isTrue);
    expect(blankAccount.reason, RelayRoundRejectReason.emptyAccount);
    expect(blankAccount.state, closed2);
  });

  test(
    '11. an explicit overtaken closure for the exact open N with a non-empty account closes it',
    () {
      const open4 = (openRound: 4, lastClosedRound: null);
      final closed = _overtakenClose(4, open4);
      expect(closed.rejected, isFalse);
      expect(closed.state, (openRound: null, lastClosedRound: 4));

      final wrongNumber = _overtakenClose(5, open4);
      expect(wrongNumber.rejected, isTrue);
      expect(wrongNumber.reason, RelayRoundRejectReason.wrongOpenRound);
      expect(wrongNumber.state, open4);

      final blankAccount = _overtakenClose(4, open4, account: '');
      expect(blankAccount.rejected, isTrue);
      expect(blankAccount.reason, RelayRoundRejectReason.emptyAccount);
      expect(blankAccount.state, open4);
    },
  );

  // BUILD 53 correction: relayHandoffAdmissionKey() -- deterministic,
  // stable, and unambiguous across all four components.
  group('relayHandoffAdmissionKey', () {
    test('the same inputs produce the same key across separate calls', () {
      final first = relayHandoffAdmissionKey(
        targetSessionId: 'architect-1',
        sourceMessageIdentity: 'builder-1:round-1',
        kind: 'complete',
        number: 1,
      );
      final second = relayHandoffAdmissionKey(
        targetSessionId: 'architect-1',
        sourceMessageIdentity: 'builder-1:round-1',
        kind: 'complete',
        number: 1,
      );
      expect(first, second);
    });

    test('changing any single component changes the key', () {
      const base = (
        targetSessionId: 'architect-1',
        sourceMessageIdentity: 'builder-1:round-1',
        kind: 'complete',
        number: 1,
      );
      String keyFor({
        String? targetSessionId,
        String? sourceMessageIdentity,
        String? kind,
        int? number,
      }) => relayHandoffAdmissionKey(
        targetSessionId: targetSessionId ?? base.targetSessionId,
        sourceMessageIdentity:
            sourceMessageIdentity ?? base.sourceMessageIdentity,
        kind: kind ?? base.kind,
        number: number ?? base.number,
      );

      final original = keyFor();
      expect(keyFor(targetSessionId: 'architect-2'), isNot(original));
      expect(
        keyFor(sourceMessageIdentity: 'builder-1:round-2'),
        isNot(original),
      );
      expect(keyFor(kind: 'start'), isNot(original));
      expect(keyFor(number: 2), isNot(original));
    });

    test('length-prefixing prevents delimiter-collision ambiguity', () {
      // Without length-prefixing, "ab"+"c" and "a"+"bc" (concatenated with
      // a plain separator) could collide. These must never produce the
      // same key.
      final a = relayHandoffAdmissionKey(
        targetSessionId: 'ab',
        sourceMessageIdentity: 'c',
        kind: 'start',
        number: 1,
      );
      final b = relayHandoffAdmissionKey(
        targetSessionId: 'a',
        sourceMessageIdentity: 'bc',
        kind: 'start',
        number: 1,
      );
      expect(a, isNot(b));
    });
  });
}
