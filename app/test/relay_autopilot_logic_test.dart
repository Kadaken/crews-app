// BUILD 51/52: pure Relay-autopilot stop-state logic. No UI, no timers, no
// sending, no side effects -- table-driven tests against
// evaluateRelayAutopilotTransition(), built around BUILD 22's existing
// parseRelayReply() contract (reused exactly, never reimplemented).
//
// BUILD 52 correction (Coordinator decision, 2026-09-17): both Start N and
// Complete N are deliverable handoffs now. The literal Complete N marker
// no longer stops the loop by itself -- only the explicit `workComplete`
// input does.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

const _kInitial = kInitialRelayAutopilotState;

void main() {
  group('one valid handoff continues with the exact addressed text', () {
    test(
      'a valid Architect Start N continues with the exact To Builder: text',
      () {
        final decision = evaluateRelayAutopilotTransition(
          replyContent: 'Start 3\n\nTo Builder:\ndo the thing\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(decision.shouldContinue, isTrue);
        expect(decision.reason, isNull);
        expect(decision.handoff?.kind, 'start');
        expect(decision.handoff?.number, 3);
        expect(decision.handoff?.toOther, 'do the thing');
        expect(decision.state.architectLastRound, 3);
        expect(decision.state.builderLastRound, isNull);
      },
    );

    test(
      'a valid Builder Start N continues with the exact To Architect: text',
      () {
        final decision = evaluateRelayAutopilotTransition(
          replyContent: 'Start 4\n\nTo Architect:\nreview this\n',
          role: 'builder',
          state: _kInitial,
        );
        expect(decision.shouldContinue, isTrue);
        expect(decision.reason, isNull);
        expect(decision.handoff?.toOther, 'review this');
        expect(decision.state.builderLastRound, 4);
        expect(decision.state.architectLastRound, isNull);
      },
    );

    test(
      'a valid Builder Complete N is deliverable and carries the exact To Architect: text',
      () {
        final decision = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Architect:\nfinished this round\n',
          role: 'builder',
          state: _kInitial,
        );
        expect(decision.shouldContinue, isTrue);
        expect(decision.reason, isNull);
        expect(decision.handoff?.kind, 'complete');
        expect(decision.handoff?.number, 1);
        expect(decision.handoff?.toOther, 'finished this round');
        expect(decision.state.builderLastRound, 1);
      },
    );
  });

  group('nine deterministic stop reasons, one isolated row each', () {
    test('1. marker missing entirely stops as malformedHandoff', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'just some narration, no marker at all',
        role: 'architect',
        state: _kInitial,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.malformedHandoff);
      expect(decision.handoff, isNull);
    });

    test(
      '1b. a valid marker with an empty addressed block stops as malformedHandoff',
      () {
        final decision = evaluateRelayAutopilotTransition(
          replyContent: 'Start 1\n\nTo you:\nonly a private note\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(decision.shouldContinue, isFalse);
        expect(decision.reason, RelayAutopilotStopReason.malformedHandoff);
      },
    );

    test('2. owner input arrived stops as ownerInput', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        ownerInputArrived: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.ownerInput);
    });

    test('3. Coordinator input arrived stops as coordinatorInput', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        coordinatorInputArrived: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.coordinatorInput);
    });

    test('4. an unanswered question stops as unansweredQuestion', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        hasUnansweredQuestion: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.unansweredQuestion);
    });

    test('5. the turn ended in an error stops as turnError', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        turnErrored: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.turnError);
    });

    test('6. a usage or turn limit reached stops as limitReached', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        limitReached: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.limitReached);
    });

    test(
      '7. explicit whole-work completion (workComplete) stops as complete and yields no handoff -- the literal Complete N marker alone does not',
      () {
        final literalCompleteAlone = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Builder:\nall done for this round\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(
          literalCompleteAlone.shouldContinue,
          isTrue,
          reason:
              'a Complete N marker is deliverable by itself, not a stop signal',
        );

        final explicitWorkComplete = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Builder:\nall done for this round\n',
          role: 'architect',
          state: _kInitial,
          workComplete: true,
        );
        expect(explicitWorkComplete.shouldContinue, isFalse);
        expect(explicitWorkComplete.reason, RelayAutopilotStopReason.complete);
        expect(explicitWorkComplete.handoff, isNull);
      },
    );

    test('8. pause requested stops as paused', () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        pauseRequested: true,
      );
      expect(decision.shouldContinue, isFalse);
      expect(decision.reason, RelayAutopilotStopReason.paused);
    });

    test(
      '9. the same role attempting the same Start N again stops as repeatedRound',
      () {
        final first = evaluateRelayAutopilotTransition(
          replyContent: 'Start 5\n\nTo Builder:\ndo it\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(first.shouldContinue, isTrue);

        final second = evaluateRelayAutopilotTransition(
          replyContent: 'Start 5\n\nTo Builder:\ndo it again\n',
          role: 'architect',
          state: first.state,
        );
        expect(second.shouldContinue, isFalse);
        expect(second.reason, RelayAutopilotStopReason.repeatedRound);
        expect(
          second.handoff,
          isNull,
          reason: 'a repeated round must never yield a second send instruction',
        );
      },
    );

    test(
      '9b. a non-consecutive stale replay (Start 5 -> Start 6 -> Start 5) stops as repeatedRound, not just the immediately previous number',
      () {
        final startFive = evaluateRelayAutopilotTransition(
          replyContent: 'Start 5\n\nTo Builder:\nfirst round\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(startFive.shouldContinue, isTrue);

        final startSix = evaluateRelayAutopilotTransition(
          replyContent: 'Start 6\n\nTo Builder:\nsecond round\n',
          role: 'architect',
          state: startFive.state,
        );
        expect(startSix.shouldContinue, isTrue);
        expect(startSix.state.architectLastRound, 6);

        // A stale replay of the OLDER round 5 must still be rejected, even
        // though it's no longer the immediately previous number (6 is).
        final staleReplayOfFive = evaluateRelayAutopilotTransition(
          replyContent: 'Start 5\n\nTo Builder:\nstale replay\n',
          role: 'architect',
          state: startSix.state,
        );
        expect(staleReplayOfFive.shouldContinue, isFalse);
        expect(
          staleReplayOfFive.reason,
          RelayAutopilotStopReason.repeatedRound,
        );
        expect(staleReplayOfFive.handoff, isNull);
        expect(
          staleReplayOfFive.state.architectLastRound,
          6,
          reason: 'a stale replay must not move state backward or advance it',
        );
      },
    );

    test(
      '9c. the equal-current boundary (Start 5 -> Start 6 -> Start 6 again) stops as repeatedRound',
      () {
        final startFive = evaluateRelayAutopilotTransition(
          replyContent: 'Start 5\n\nTo Builder:\nfirst round\n',
          role: 'architect',
          state: _kInitial,
        );
        final startSix = evaluateRelayAutopilotTransition(
          replyContent: 'Start 6\n\nTo Builder:\nsecond round\n',
          role: 'architect',
          state: startFive.state,
        );
        expect(startSix.shouldContinue, isTrue);

        final repeatSix = evaluateRelayAutopilotTransition(
          replyContent: 'Start 6\n\nTo Builder:\nrepeat of current\n',
          role: 'architect',
          state: startSix.state,
        );
        expect(repeatSix.shouldContinue, isFalse);
        expect(repeatSix.reason, RelayAutopilotStopReason.repeatedRound);
        expect(repeatSix.handoff, isNull);
        expect(repeatSix.state.architectLastRound, 6);
      },
    );

    test(
      '9d. Architect Start 1 then Builder Complete 1 both deliver -- independent per-role progress',
      () {
        final architectStart = evaluateRelayAutopilotTransition(
          replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
          role: 'architect',
          state: _kInitial,
        );
        expect(architectStart.shouldContinue, isTrue);

        final builderComplete = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Architect:\ndone\n',
          role: 'builder',
          state: architectStart.state,
        );
        expect(builderComplete.shouldContinue, isTrue);
        expect(builderComplete.handoff?.kind, 'complete');
        expect(builderComplete.state.architectLastRound, 1);
        expect(builderComplete.state.builderLastRound, 1);
      },
    );

    test(
      '9e. replaying the same Builder Complete 1 (or an older Builder marker) is blocked without state advance',
      () {
        final builderComplete = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Architect:\ndone\n',
          role: 'builder',
          state: _kInitial,
        );
        expect(builderComplete.shouldContinue, isTrue);

        final replaySameComplete = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Architect:\ndone again\n',
          role: 'builder',
          state: builderComplete.state,
        );
        expect(replaySameComplete.shouldContinue, isFalse);
        expect(
          replaySameComplete.reason,
          RelayAutopilotStopReason.repeatedRound,
        );
        expect(replaySameComplete.handoff, isNull);
        expect(replaySameComplete.state.builderLastRound, 1);

        final builderStartTwo = evaluateRelayAutopilotTransition(
          replyContent: 'Start 2\n\nTo Architect:\nnext round\n',
          role: 'builder',
          state: builderComplete.state,
        );
        expect(builderStartTwo.shouldContinue, isTrue);

        // An OLDER Builder marker (round 1) after progress moved to round 2.
        final olderBuilderMarker = evaluateRelayAutopilotTransition(
          replyContent: 'Complete 1\n\nTo Architect:\nstale\n',
          role: 'builder',
          state: builderStartTwo.state,
        );
        expect(olderBuilderMarker.shouldContinue, isFalse);
        expect(
          olderBuilderMarker.reason,
          RelayAutopilotStopReason.repeatedRound,
        );
        expect(olderBuilderMarker.handoff, isNull);
        expect(olderBuilderMarker.state.builderLastRound, 2);
      },
    );
  });

  test(
    'BUILD 22 last-marker parsing: narration and an earlier superseded marker never enter the continued payload',
    () {
      final decision = evaluateRelayAutopilotTransition(
        replyContent:
            'Some narration first.\n'
            'Start 1\n\n'
            'To Builder:\nstale, superseded text\n\n'
            'Start 2\n\n'
            'To Builder:\nthe real handoff\n',
        role: 'architect',
        state: _kInitial,
      );
      expect(decision.shouldContinue, isTrue);
      expect(decision.handoff?.number, 2);
      expect(decision.handoff?.toOther, 'the real handoff');
      expect(decision.handoff?.toOther, isNot(contains('stale')));
      expect(decision.handoff?.toOther, isNot(contains('narration')));
    },
  );

  test(
    'normal opposite-role use of the same number does not trigger the repeated-round guard',
    () {
      final architectStart = evaluateRelayAutopilotTransition(
        replyContent: 'Start 7\n\nTo Builder:\nbuild it\n',
        role: 'architect',
        state: _kInitial,
      );
      expect(architectStart.shouldContinue, isTrue);

      // Builder's own reply legitimately uses the SAME number 7 for its
      // own Complete/Start -- must never be misread as architect's repeat.
      final builderComplete = evaluateRelayAutopilotTransition(
        replyContent: 'Complete 7\n\nTo Architect:\ndone\n',
        role: 'builder',
        state: architectStart.state,
      );
      expect(
        builderComplete.shouldContinue,
        isTrue,
        reason:
            "builder's own Complete 7 is not architect's repeat, and "
            'Complete is itself deliverable',
      );

      // A separate hypothetical branch off the SAME starting state (not
      // sequential with builderComplete above): builder's own Start 7 is
      // still perfectly valid here too, since builderLastRound is still
      // null on this branch.
      final builderStart = evaluateRelayAutopilotTransition(
        replyContent: 'Start 7\n\nTo Architect:\nnew round for builder\n',
        role: 'builder',
        state: architectStart.state,
      );
      expect(
        builderStart.shouldContinue,
        isTrue,
        reason: "builder's own Start 7 is not architect's repeat",
      );
    },
  );

  test('a stopped transition does not advance the accepted-round state', () {
    final started = evaluateRelayAutopilotTransition(
      replyContent: 'Start 9\n\nTo Builder:\ngo\n',
      role: 'architect',
      state: _kInitial,
    );
    expect(started.shouldContinue, isTrue);

    final stoppedByOwner = evaluateRelayAutopilotTransition(
      replyContent: 'Start 10\n\nTo Builder:\nnext round\n',
      role: 'architect',
      state: started.state,
      ownerInputArrived: true,
    );
    expect(stoppedByOwner.shouldContinue, isFalse);
    expect(
      stoppedByOwner.state.architectLastRound,
      9,
      reason: 'a stopped transition must not advance the accepted round',
    );
    expect(identical(stoppedByOwner.state, started.state), isTrue);
  });

  test(
    'overlap precedence is stable: pause and human/Coordinator intervention beat an otherwise valid handoff, workComplete beats a deliverable marker, and each beats the next in the documented fixed order',
    () {
      // Documented precedence (evaluateRelayAutopilotTransition's own
      // comment): paused > ownerInput > coordinatorInput > unansweredQuestion
      // > turnError > limitReached > workComplete > parsed-content reasons.
      final allSet = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        ownerInputArrived: true,
        coordinatorInputArrived: true,
        hasUnansweredQuestion: true,
        turnErrored: true,
        limitReached: true,
        workComplete: true,
        pauseRequested: true,
      );
      expect(allSet.reason, RelayAutopilotStopReason.paused);

      final withoutPause = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        ownerInputArrived: true,
        coordinatorInputArrived: true,
        hasUnansweredQuestion: true,
        turnErrored: true,
        limitReached: true,
        workComplete: true,
      );
      expect(withoutPause.reason, RelayAutopilotStopReason.ownerInput);

      final withoutPauseOrOwner = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        coordinatorInputArrived: true,
        hasUnansweredQuestion: true,
        turnErrored: true,
        limitReached: true,
        workComplete: true,
      );
      expect(
        withoutPauseOrOwner.reason,
        RelayAutopilotStopReason.coordinatorInput,
      );

      final onlyWorkComplete = evaluateRelayAutopilotTransition(
        replyContent: 'Start 1\n\nTo Builder:\ndo it\n',
        role: 'architect',
        state: _kInitial,
        workComplete: true,
      );
      expect(
        onlyWorkComplete.reason,
        RelayAutopilotStopReason.complete,
        reason:
            'workComplete must beat an otherwise fully valid, deliverable marker',
      );
    },
  );
}
