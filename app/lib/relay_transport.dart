// BUILD 52: one unified Relay transport around BUILD 51's pure state
// transition (evaluateRelayAutopilotTransition) and Crews's existing
// session-explicit send path. One parser (parseRelayReply), one stop
// decision (evaluateRelayAutopilotTransition), one delivery engine --
// this file. No watcher process, no second parser, no second relay loop,
// no terminal emulator, no screen-scraping.
//
// Every external effect (sending, writing the private Relay log, durably
// claiming a one-time starting instruction, reading real composer text,
// reading whether a role is working, and the clock) is an injected
// interface, so the whole engine is testable with fakes -- no live
// bridge, no real agents, no sleeps, no desktop input tools.
import 'main.dart'
    show
        ParsedRelayReply,
        RelayAutopilotState,
        RelayRoundEventKind,
        RelayRoundRejectReason,
        RelayRoundState,
        evaluateRelayAutopilotTransition,
        evaluateRelayRoundEvent,
        kInitialRelayAutopilotState,
        relayForwardComposerText,
        relayHandoffAdmissionKey;

/// A stable reference to one Relay-pair session. Crews's real CrewsSession
/// carries far more than this; the transport only ever needs the id.
typedef RelaySessionRef = ({String id});

/// BUILD 57: the truthful outcome of one [RelaySendPort.send] call.
/// Distinguishes "the backend has durably admitted this exact keyed
/// target turn" from "the target is busy and this exact delivery is
/// durably queued for later admission" from "no admission was
/// confirmed". A [RelaySendPort] implementation must never report
/// [RelaySendAdmitted] merely because its own method returned normally,
/// a UI bubble appeared, or the stream emitted some earlier event --
/// only a confirmed admission, including the backend's own idempotent
/// already-admitted response for a retried key, counts.
sealed class RelaySendOutcome {
  const RelaySendOutcome();
}

/// The backend durably admitted this exact keyed target turn -- freshly,
/// or as the idempotent already-admitted response to a retried key. For
/// an ordinary, unkeyed owner send this simply means the request reached
/// the target session normally; nothing about ordinary send semantics
/// changes.
///
/// BUILD 57 correction (Coordinator return, 2026-09-17): [alreadyAdmitted]
/// carries the backend's own `already_admitted` truth -- false for the
/// one fresh winner that actually caused a new turn to exist, true for
/// every later idempotent duplicate. A caller (the kickoff path) that
/// must report "did THIS call cause a send" rather than "is it admitted
/// at all" needs this distinction; collapsing both into one flag was the
/// established one-winner kickoff contract's own regression.
class RelaySendAdmitted extends RelaySendOutcome {
  const RelaySendAdmitted({this.alreadyAdmitted = false});
  final bool alreadyAdmitted;
}

/// The target is busy; this exact delivery is durably queued for later
/// admission. Not a failure -- the caller must keep the delivery
/// pending, under the SAME key, rather than mark anything forwarded.
class RelaySendPending extends RelaySendOutcome {
  const RelaySendPending();
}

/// No admission was confirmed -- the request, stream, or transport
/// failed. Safe to retry under the same key: the backend's own
/// keyed-turn admission is the sole authority on whether a retry turns
/// out to be a duplicate of an admission that actually happened.
class RelaySendFailed extends RelaySendOutcome {
  const RelaySendFailed(this.message);
  final String message;
}

/// Sends Crews's own session-explicit turn -- the exact equivalent of the
/// Crews transport's "role-correct Enter", stronger here: a real send
/// through the target session's existing backend/send callback, never a
/// synthetic keypress into a terminal.
abstract class RelaySendPort {
  /// BUILD 53 correction: [handoffAdmissionKey], when non-empty, threads
  /// the stable Relay handoff-admission key (see relayHandoffAdmissionKey())
  /// down to the real `/send` turn-admission gate. An ordinary owner send
  /// never sets this -- its wire shape and behavior are completely
  /// unchanged.
  ///
  /// BUILD 57 correction: returns the real [RelaySendOutcome] instead of
  /// `void` -- a caller that needs to know whether a keyed send was
  /// actually admitted (every Relay handoff/kickoff) can no longer infer
  /// success from this method merely completing.
  ///
  /// [relayForwardSourceSessionId]/[relayForwardKey], when non-empty,
  /// name the ORIGINAL source reply this keyed send is forwarding --
  /// carried only so a production implementation can persist that
  /// identity alongside a busy delivery it must durably queue, and mark
  /// exactly that reply forwarded once the queued retry is actually
  /// admitted. Always empty for an ordinary owner send, and for a
  /// kickoff (which has no source reply to mark).
  Future<RelaySendOutcome> send({
    required String sessionId,
    required String text,
    String handoffAdmissionKey = '',
    String relayForwardSourceSessionId = '',
    String relayForwardKey = '',
  });
}

/// The existing private Relay-log/file boundary (already backing
/// `_sendRelayForwardNow`'s `_bridge.writeRelayLog`). Returns the
/// project-root-relative path the caller then turns into the one-line
/// pointer via the existing `relayForwardComposerText()`.
abstract class RelayFileWriter {
  Future<String> writeRelayLog({
    required String fromRole,
    required int number,
    required String text,
  });
}

/// Durable, atomic one-time claim of "the starting instruction for this
/// crew/pair has been sent" -- survives a restart, and two concurrent
/// callers racing this must produce exactly one winner. BUILD 52
/// correction: backed in production by `POST /session/relay-start-claim`
/// (a narrow, single-purpose backend operation that atomically checks
/// and sets `relay_starting_instruction_sent_at` on the Architect
/// session, under its own session lock). `openOrReopenCrew` is not yet
/// called from production UI (no crew-open flow exists on this branch),
/// but the durable store this interface stands in for now genuinely
/// exists.
abstract class RelayClaimStore {
  /// BUILD 52 correction (Architect return, 2026-09-17): explicitly
  /// Architect-session-based, not an arbitrary crew identifier. The real
  /// backend endpoint (`POST /session/relay-start-claim`) accepts ONLY an
  /// existing, paired Architect `session_id` and rejects anything else --
  /// a distinct "crew id" concept was never real. Returns true exactly
  /// once per [architectSessionId], for whichever caller wins the race;
  /// every subsequent (or concurrent losing) call returns false.
  Future<bool> tryClaimStart(String architectSessionId);
}

/// Reads Crews's OWN composer state directly -- never pixels, never a
/// terminal screen-scrape.
abstract class RelayInputSnapshot {
  /// The real, byte-for-byte text currently staged in [sessionId]'s
  /// composer, or empty/null if there is none. A grey suggestion is
  /// presentation only and must never be returned here.
  String? realOwnerText(String sessionId);
}

/// The existing per-message forwarded/idempotency mark
/// (`_bridge.markRelayForwarded`) -- disk-persisted so a client restart
/// can't forget it and re-forward already-sent work as if it were new.
/// Distinct from [RelayClaimStore]: this marks one already-forwarded
/// REPLY by its own key; the claim store marks the crew's first-ever
/// starting kickoff.
abstract class RelayForwardMarker {
  Future<void> markForwarded({required String sessionId, required String key});
}

/// The existing in-memory "already forwarded" set
/// (`_relayForwardedKeys`) that the UI reads THIS process run, updated
/// alongside the durable mark above so both agree immediately, not just
/// after the next reload.
abstract class RelayLiveMarkSink {
  void markForwarded(String key);
}

/// Whether any role in the crew is currently mid-turn.
abstract class RelayWorkingState {
  bool isAnyRoleWorking();
}

/// Injected clock so alarm evaluation is pure and deterministic in tests
/// -- never a real sleeping loop.
abstract class RelayClock {
  DateTime now();
}

/// One transport-owned pending delivery that failed before it reached the
/// send call -- e.g. a process crash between writing the Relay log and
/// actually sending. Retried/completed at most once per [idempotencyKey];
/// never sent twice, never glued onto other text.
typedef RelayPendingDelivery = ({
  String idempotencyKey,
  String sessionId,
  String text,
});

sealed class RelayDeliveryOutcome {
  const RelayDeliveryOutcome();
}

/// A real send happened. [filePath] is set whenever the payload went
/// through the private-file boundary (always for agent-to-agent
/// handoffs; only above the 400-character threshold for control text).
class RelayDelivered extends RelayDeliveryOutcome {
  const RelayDelivered({
    required this.state,
    required this.sentText,
    this.filePath,
  });

  final RelayAutopilotState state;
  final String sentText;
  final String? filePath;
}

/// Nothing was sent. [reason] is BUILD 51's own stop reason when the
/// block came from the parsed reply/explicit stop inputs, or one of the
/// transport-level reasons below when the block is about delivery itself
/// (real owner text present, or this exact idempotency key already sent).
class RelayBlocked extends RelayDeliveryOutcome {
  const RelayBlocked(this.reason, this.state);

  final Object reason; // RelayAutopilotStopReason or RelayBlockReason
  final RelayAutopilotState state;
}

enum RelayBlockReason { ownerTextPresent, alreadyDelivered }

/// BUILD 57: the target is busy. Not forwarded, not failed -- the exact
/// identity a later retry (from a durably persisted queue entry, even
/// across a restart) needs to finish this SAME delivery under the SAME
/// [admissionKey], then mark the ORIGINAL [fromSessionId]/[forwardKey]
/// forwarded once it is actually admitted. Never regenerate a new key
/// for the retry.
class RelayPending extends RelayDeliveryOutcome {
  const RelayPending({
    required this.state,
    required this.admissionKey,
    required this.sessionId,
    required this.text,
    required this.fromSessionId,
    required this.forwardKey,
    this.filePath,
  });

  final RelayAutopilotState state;
  final String admissionKey;
  final String sessionId;
  final String text;
  final String fromSessionId;
  final String forwardKey;
  final String? filePath;
}

/// BUILD 57: no admission was confirmed -- the request, stream, or
/// transport failed. Not forwarded. Retryable under the same
/// [admissionKey]; the backend's own keyed-turn admission decides
/// whether a retry turns out to be a duplicate of a real admission.
class RelayFailed extends RelayDeliveryOutcome {
  const RelayFailed({
    required this.state,
    required this.message,
    required this.admissionKey,
  });

  final RelayAutopilotState state;
  final String message;
  final String admissionKey;
}

/// One unified Relay transport. Pure core logic; every effect goes
/// through the injected ports above.
class RelayTransport {
  RelayTransport({
    required this.send,
    required this.fileWriter,
    required this.forwardMarker,
    required this.liveMarkSink,
    required this.claimStore,
    required this.inputSnapshot,
    required this.workingState,
    required this.clock,
  });

  final RelaySendPort send;
  final RelayFileWriter fileWriter;
  final RelayForwardMarker forwardMarker;
  final RelayLiveMarkSink liveMarkSink;
  final RelayClaimStore claimStore;
  final RelayInputSnapshot inputSnapshot;
  final RelayWorkingState workingState;
  final RelayClock clock;

  // Idempotency marks for completed/retried transport-owned deliveries,
  // keyed by RelayPendingDelivery.idempotencyKey. This is the transport's
  // own in-memory bookkeeping for "sent at most once THIS process run" --
  // separate from RelayClaimStore's durable, cross-restart claim.
  final Set<String> _deliveredIdempotencyKeys = {};

  /// Behaviors 1+2: opening/reopening a crew always preserves the exact
  /// session ids it was given (the transport never creates or replaces a
  /// session -- that stays production's job) and sends the starting
  /// instruction exactly once ever, atomically, even across two
  /// concurrent calls.
  ///
  /// BUILD 52 correction (Architect return, 2026-09-17): [crewId] is an
  /// identity input for this call ONLY (kept in case a future caller
  /// needs to distinguish crews by something other than the Architect
  /// session) -- it is never passed anywhere; the sole identity that
  /// matters is [architect].id.
  ///
  /// BUILD 57 correction: the pre-send [RelayClaimStore] claim is no
  /// longer this call's authority. A durable one-shot claim won BEFORE
  /// the send, then never followed by a real admission (a failed or
  /// lost send), could permanently block every future retry -- the claim
  /// was already spent. The starting instruction is now just another
  /// keyed Relay send, using the SAME atomic keyed-turn admission every
  /// other handoff already goes through: a stable key derived from the
  /// Architect session id. A retry with that key either freshly admits
  /// (no kickoff turn exists yet), finds the earlier attempt already
  /// admitted (the idempotent duplicate response), or -- only if it
  /// genuinely lost a concurrent race for the still-in-flight first
  /// attempt -- reports pending, never a false success. No second claim
  /// mechanism, no generic job system: the existing backend admission
  /// authority (behavior 8) is reused, not duplicated.
  Future<RelayOpenOutcome> openOrReopenCrew({
    required String crewId,
    required RelaySessionRef coordinator,
    required RelaySessionRef architect,
    required RelaySessionRef builder,
    required String startingInstructionText,
  }) async {
    final admissionKey = relayHandoffAdmissionKey(
      targetSessionId: architect.id,
      sourceMessageIdentity: 'relay-kickoff',
      kind: 'kickoff',
      number: 0,
    );
    final outcome = await send.send(
      sessionId: architect.id,
      text: startingInstructionText,
      handoffAdmissionKey: admissionKey,
    );
    return (
      coordinator: coordinator,
      architect: architect,
      builder: builder,
      // Preserves the established one-winner meaning: true for exactly
      // the fresh admission THIS call caused, false for an idempotent
      // duplicate (already admitted -- no further turn needed, but this
      // call did not cause it), pending, or failed alike.
      startingInstructionSent:
          outcome is RelaySendAdmitted && !outcome.alreadyAdmitted,
    );
  }

  /// The ONE prepared-handoff effect operation. Both this transport's own
  /// policy-driven [deliverAgentHandoff] and production's
  /// `_sendRelayForwardNow()` delegate here -- no parallel write/mark/send
  /// sequence exists anywhere else. Exact order (BUILD 52 correction):
  /// write the private Relay log, persist the durable forwarded/
  /// idempotency mark, update the live in-memory mark, then send the
  /// one-line pointer to the exact target session.
  ///
  /// BUILD 53 correction (Architect return, 2026-09-17): effect order is
  /// now write -> request the idempotent exact-session turn admission ->
  /// persist the durable forwarded mark -> update the live mark -> return.
  /// The forwarded mark moves AFTER confirmed admission on purpose: if the
  /// send throws (before or during admission), nothing is marked forwarded
  /// yet, so a retry re-attempts the real delivery instead of believing a
  /// handoff was forwarded that the target session never actually admitted.
  ///
  /// BUILD 57 correction: "confirmed admission" is now [send]'s own
  /// truthful [RelaySendOutcome], not merely the call returning. Only
  /// [RelaySendAdmitted] marks the source reply forwarded.
  /// [RelaySendPending] (the target is busy) and [RelaySendFailed] both
  /// return without marking anything forwarded, carrying the exact same
  /// [admissionKey] and source-forward identity a caller needs to retry
  /// this same delivery later -- across a restart if needed -- and land
  /// on exactly one admitted turn and exactly one forwarded mark.
  Future<RelayDeliveryOutcome> deliverPreparedHandoff({
    required ParsedRelayReply handoff,
    required String fromRole,
    required RelaySessionRef fromSession,
    required RelaySessionRef toSession,
    required String forwardKey,
    required RelayAutopilotState state,
  }) async {
    final filePath = await fileWriter.writeRelayLog(
      fromRole: fromRole,
      number: handoff.number,
      text: handoff.toOther,
    );
    final sentText = relayForwardComposerText(
      kind: handoff.kind,
      number: handoff.number,
      toOther: handoff.toOther,
      relayLogPath: filePath,
    );
    final admissionKey = relayHandoffAdmissionKey(
      targetSessionId: toSession.id,
      sourceMessageIdentity: forwardKey,
      kind: handoff.kind,
      number: handoff.number,
    );
    final outcome = await send.send(
      sessionId: toSession.id,
      text: sentText,
      handoffAdmissionKey: admissionKey,
      relayForwardSourceSessionId: fromSession.id,
      relayForwardKey: forwardKey,
    );
    switch (outcome) {
      case RelaySendAdmitted():
        await forwardMarker.markForwarded(
          sessionId: fromSession.id,
          key: forwardKey,
        );
        liveMarkSink.markForwarded(forwardKey);
        return RelayDelivered(
          state: state,
          sentText: sentText,
          filePath: filePath,
        );
      case RelaySendPending():
        return RelayPending(
          state: state,
          admissionKey: admissionKey,
          sessionId: toSession.id,
          text: sentText,
          fromSessionId: fromSession.id,
          forwardKey: forwardKey,
          filePath: filePath,
        );
      case RelaySendFailed(:final message):
        return RelayFailed(
          state: state,
          message: message,
          admissionKey: admissionKey,
        );
    }
  }

  /// BUILD 53: the one-open-round gate in front of [deliverPreparedHandoff].
  /// A rejected [evaluateRelayRoundEvent] call NEVER reaches
  /// [deliverPreparedHandoff] -- no send, no state advance, [roundState]
  /// returned unchanged. `auditClose`/`overtakenClose` close the round with
  /// no send at all, since neither invents a Builder handoff.
  ///
  /// State becomes authoritative only on a successful return: if the
  /// underlying write/mark/send throws (e.g. mid-`Complete N` delivery),
  /// this call throws too and the caller's last-known [roundState] (from
  /// its own prior successful call) is still the open round -- safe to
  /// retry once, with no risk of marking a round closed that was never
  /// actually delivered.
  ///
  /// BUILD 53 correction (Architect return, 2026-09-17): the parsed
  /// [handoff] is the sole source of truth for `start`/`complete` -- its
  /// `kind`/`number` are validated against the requested [kind]/[number]
  /// BEFORE anything else runs, and any mismatch throws immediately, with
  /// no file write, no mark, no send. [role] is the one role input: it
  /// gates the round event AND is what gets delivered as the handoff's
  /// `fromRole`, so gate and payload can never disagree about who sent it.
  Future<RelayRoundHandoffOutcome> deliverRoundHandoff({
    required RelayRoundEventKind kind,
    required String role,
    required int number,
    required RelayRoundState roundState,
    String account = '',
    ParsedRelayReply? handoff,
    RelaySessionRef? fromSession,
    RelaySessionRef? toSession,
    String forwardKey = '',
  }) async {
    if (kind == RelayRoundEventKind.start ||
        kind == RelayRoundEventKind.complete) {
      final expectedHandoffKind = kind == RelayRoundEventKind.start
          ? 'start'
          : 'complete';
      if (handoff == null ||
          handoff.kind != expectedHandoffKind ||
          handoff.number != number) {
        throw ArgumentError(
          'deliverRoundHandoff: the requested $kind $number does not match '
          'the parsed handoff (${handoff?.kind} ${handoff?.number}) -- the '
          'gate and the delivered payload must never disagree.',
        );
      }
    }

    final decision = evaluateRelayRoundEvent(
      kind: kind,
      role: role,
      number: number,
      state: roundState,
      account: account,
    );
    if (decision.rejected) {
      return RelayRoundHandoffRejected(
        decision.reason!,
        decision.message!,
        decision.state,
      );
    }
    if (kind == RelayRoundEventKind.auditClose ||
        kind == RelayRoundEventKind.overtakenClose) {
      return RelayRoundHandoffClosed(decision.state);
    }

    final outcome = await deliverPreparedHandoff(
      handoff: handoff!,
      fromRole: role,
      fromSession: fromSession!,
      toSession: toSession!,
      forwardKey: forwardKey,
      state: kInitialRelayAutopilotState,
    );
    // BUILD 57 correction: deliverPreparedHandoff() can now return a
    // truthful busy/failed outcome instead of always delivering (or
    // throwing) -- a round event's state must stay exactly as
    // uncommitted as an outright throw would have left it (see the class
    // doc above) whenever the underlying delivery wasn't actually
    // admitted.
    switch (outcome) {
      case RelayDelivered(:final sentText, :final filePath):
        return RelayRoundHandoffSent(decision.state, sentText, filePath);
      case RelayPending():
        return RelayRoundHandoffPending(decision.state, outcome);
      case RelayFailed(:final message):
        return RelayRoundHandoffFailed(decision.state, message, outcome);
      case RelayBlocked():
        // deliverPreparedHandoff() never returns RelayBlocked -- only
        // deliverAgentHandoff()'s own autopilot-stop check does.
        throw StateError(
          'deliverRoundHandoff: unreachable RelayBlocked from '
          'deliverPreparedHandoff()',
        );
    }
  }

  /// Behaviors 3-6, 9, 10: evaluates the reply through BUILD 51's own
  /// transition, gathering its explicit stop inputs from the injected
  /// ports (never from prose), and on a genuine continue, delivers the
  /// handoff via [deliverPreparedHandoff] -- the exact target session,
  /// and only that session.
  Future<RelayDeliveryOutcome> deliverAgentHandoff({
    required String replyContent,
    required String fromRole,
    required RelaySessionRef fromSession,
    required RelaySessionRef toSession,
    required RelayAutopilotState state,
    required String forwardKey,
    bool coordinatorInputArrived = false,
    bool hasUnansweredQuestion = false,
    bool turnErrored = false,
    bool limitReached = false,
    bool workComplete = false,
    bool pauseRequested = false,
  }) async {
    // Behavior 9/10: real owner text in the TARGET's composer blocks
    // delivery; a grey suggestion is presentation-only and is never
    // returned by realOwnerText, so it can never reach this check.
    final ownerText = inputSnapshot.realOwnerText(toSession.id);
    final ownerInputArrived = ownerText != null && ownerText.isNotEmpty;

    final decision = evaluateRelayAutopilotTransition(
      replyContent: replyContent,
      role: fromRole,
      state: state,
      ownerInputArrived: ownerInputArrived,
      coordinatorInputArrived: coordinatorInputArrived,
      hasUnansweredQuestion: hasUnansweredQuestion,
      turnErrored: turnErrored,
      limitReached: limitReached,
      workComplete: workComplete,
      pauseRequested: pauseRequested,
    );
    if (!decision.shouldContinue) {
      return RelayBlocked(decision.reason!, decision.state);
    }

    return deliverPreparedHandoff(
      handoff: decision.handoff!,
      fromRole: fromRole,
      fromSession: fromSession,
      toSession: toSession,
      forwardKey: forwardKey,
      state: decision.state,
    );
  }

  /// Behaviors 7/8: non-agent control text (e.g. a nudge, an alarm
  /// notice) -- 400 characters or fewer stays inline; above that, the
  /// same private-file boundary is used and only the pointer is sent.
  /// Never a second file writer: the same [fileWriter] port as agent
  /// handoffs, just a different, transport-internal round number so its
  /// log entry never collides with a real agent round.
  Future<RelayDeliveryOutcome> deliverControlText({
    required String text,
    required RelaySessionRef toSession,
    required RelayAutopilotState state,
    required int controlRound,
  }) async {
    if (text.length <= 400) {
      await send.send(sessionId: toSession.id, text: text);
      return RelayDelivered(state: state, sentText: text);
    }
    final filePath = await fileWriter.writeRelayLog(
      fromRole: 'transport',
      number: controlRound,
      text: text,
    );
    final pointer = 'See $filePath for full detail.';
    await send.send(sessionId: toSession.id, text: pointer);
    return RelayDelivered(state: state, sentText: pointer, filePath: filePath);
  }

  /// Behavior 11: a transport-owned delivery that failed before it was
  /// actually sent (process crash, network blip -- never a case where the
  /// send itself is uncertain) is retried/completed at most once per its
  /// idempotency key.
  Future<RelayDeliveryOutcome> completePendingDelivery(
    RelayPendingDelivery pending,
    RelayAutopilotState state,
  ) async {
    if (_deliveredIdempotencyKeys.contains(pending.idempotencyKey)) {
      return RelayBlocked(RelayBlockReason.alreadyDelivered, state);
    }
    await send.send(sessionId: pending.sessionId, text: pending.text);
    _deliveredIdempotencyKeys.add(pending.idempotencyKey);
    return RelayDelivered(state: state, sentText: pending.text);
  }
}

/// The outcome of one [RelayTransport.deliverRoundHandoff] call.
sealed class RelayRoundHandoffOutcome {
  const RelayRoundHandoffOutcome(this.state);
  final RelayRoundState state;
}

/// A `start`/`complete` event was accepted and actually delivered.
class RelayRoundHandoffSent extends RelayRoundHandoffOutcome {
  const RelayRoundHandoffSent(super.state, this.sentText, this.filePath);
  final String sentText;
  final String? filePath;
}

/// An `auditClose`/`overtakenClose` event was accepted -- the round is
/// closed with no send, since neither invents a Builder handoff.
class RelayRoundHandoffClosed extends RelayRoundHandoffOutcome {
  const RelayRoundHandoffClosed(super.state);
}

/// The event was rejected before anything was sent or any state changed.
class RelayRoundHandoffRejected extends RelayRoundHandoffOutcome {
  const RelayRoundHandoffRejected(this.reason, this.message, super.state);
  final RelayRoundRejectReason reason;
  final String message;
}

/// BUILD 57: the event was accepted, but the target was busy -- the
/// delivery is durably pending under [pending]'s own admission key, not
/// forwarded, not rejected. [decision.state] (the round's own gate
/// state) is the same value the caller had before this call, since
/// nothing was actually delivered yet.
class RelayRoundHandoffPending extends RelayRoundHandoffOutcome {
  const RelayRoundHandoffPending(super.state, this.pending);
  final RelayPending pending;
}

/// BUILD 57: the event was accepted, but no admission was confirmed --
/// the request, stream, or transport failed. Retryable under
/// [failed]'s own admission key.
class RelayRoundHandoffFailed extends RelayRoundHandoffOutcome {
  const RelayRoundHandoffFailed(super.state, this.message, this.failed);
  final String message;
  final RelayFailed failed;
}

typedef RelayOpenOutcome = ({
  RelaySessionRef coordinator,
  RelaySessionRef architect,
  RelaySessionRef builder,
  bool startingInstructionSent,
});

// ---------------------------------------------------------------------
// Alarms -- pure, clock-driven evaluation. Never a sleeping loop: a
// caller (later UI/timer wiring, not this build) polls this on whatever
// cadence it likes and acts on the returned actions.
// ---------------------------------------------------------------------

enum RelayAlarmAction { none, nudge, unansweredAlarm, crewStallAlarm }

/// Immutable record of which alarms have already fired for the current
/// unanswered handoff / crew-idle stretch, so a real alarm state machine
/// never re-fires the same action every tick once it has already gone off
/// once; an answer or fresh activity resets it.
typedef RelayAlarmState = ({
  bool nudgeSent,
  bool unansweredAlarmSent,
  bool crewStallAlarmSent,
});

const RelayAlarmState kInitialRelayAlarmState = (
  nudgeSent: false,
  unansweredAlarmSent: false,
  crewStallAlarmSent: false,
);

/// Behaviors 12/13. [handoffSentAt]/[answered] drive the per-handoff
/// nudge (10 min) and unanswered alarm (20 min); [lastCrewActivity]/
/// [anyRoleWorking] independently drive the whole-crew stall alarm (20
/// min of nobody working and nothing happening). An answer resets the
/// handoff timers; active work or fresh activity resets the stall timer.
({RelayAlarmAction action, RelayAlarmState state}) evaluateRelayAlarms({
  required DateTime now,
  required DateTime? handoffSentAt,
  required bool answered,
  required DateTime? lastCrewActivity,
  required bool anyRoleWorking,
  required RelayAlarmState state,
}) {
  var next = state;
  if (answered) {
    next = (
      nudgeSent: false,
      unansweredAlarmSent: false,
      crewStallAlarmSent: next.crewStallAlarmSent,
    );
  }
  if (anyRoleWorking || lastCrewActivity == null) {
    next = (
      nudgeSent: next.nudgeSent,
      unansweredAlarmSent: next.unansweredAlarmSent,
      crewStallAlarmSent: false,
    );
  }

  RelayAlarmAction action = RelayAlarmAction.none;

  if (!answered && handoffSentAt != null) {
    final elapsed = now.difference(handoffSentAt);
    if (elapsed >= const Duration(minutes: 20) && !next.unansweredAlarmSent) {
      action = RelayAlarmAction.unansweredAlarm;
      next = (
        nudgeSent: true,
        unansweredAlarmSent: true,
        crewStallAlarmSent: next.crewStallAlarmSent,
      );
    } else if (elapsed >= const Duration(minutes: 10) && !next.nudgeSent) {
      action = RelayAlarmAction.nudge;
      next = (
        nudgeSent: true,
        unansweredAlarmSent: next.unansweredAlarmSent,
        crewStallAlarmSent: next.crewStallAlarmSent,
      );
    }
  }

  // Independent alarm: only considered when the handoff alarms above
  // didn't already produce an action this tick.
  if (action == RelayAlarmAction.none &&
      !anyRoleWorking &&
      lastCrewActivity != null) {
    final idle = now.difference(lastCrewActivity);
    if (idle >= const Duration(minutes: 20) && !next.crewStallAlarmSent) {
      action = RelayAlarmAction.crewStallAlarm;
      next = (
        nudgeSent: next.nudgeSent,
        unansweredAlarmSent: next.unansweredAlarmSent,
        crewStallAlarmSent: true,
      );
    }
  }

  return (action: action, state: next);
}
