// BUILD 62: the ten-minute owner-wait latch, driven by a fake scheduler.
import 'package:crews_app/crew_owner_wait.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements OwnerWaitTimer {
  _FakeTimer(this.due, this.fire);
  final Duration due;
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

class _Clock {
  Duration now = Duration.zero;
  final List<_FakeTimer> timers = [];
  OwnerWaitTimer schedule(Duration after, void Function() fire) {
    final timer = _FakeTimer(now + after, fire);
    timers.add(timer);
    return timer;
  }

  /// Runs every timer due by [to], including cancelled ones a stale
  /// callback might still fire, to prove the latch ignores them.
  void advanceTo(Duration to) {
    now = to;
    for (final timer in List.of(timers)) {
      if (timer.due <= now) timer.fire();
    }
  }
}

const _nine59 = Duration(minutes: 9, seconds: 59);
const _ten = Duration(minutes: 10);

void main() {
  late _Clock clock;
  late List<String> expired;
  late CrewOwnerWait wait;

  setUp(() {
    clock = _Clock();
    expired = [];
    wait = CrewOwnerWait(onExpired: expired.add, scheduler: clock.schedule);
  });

  test('parser accepts only the explicit owner-name form', () {
    expect(blockingOwnerQuestion('Owner: which port?'), 'which port?');
    expect(blockingOwnerQuestion('text\n**Owner:** ship it?'), 'ship it?');
    expect(
      blockingOwnerQuestion('> Owner: BLOCKING: ship it?'),
      'BLOCKING: ship it?',
    );
    expect(
      blockingOwnerQuestion('- Owner:   Google has ended support.\nWhich?'),
      'Google has ended support.',
    );
    expect(blockingOwnerQuestion('Owner: NOT BLOCKING which port?'), '');
    expect(blockingOwnerQuestion('Owner: nothing'), '');
    expect(blockingOwnerQuestion('Owner:'), '');
    expect(blockingOwnerQuestion('Should I ship it?'), '');
    expect(blockingOwnerQuestion('Coordinator: which port?'), '');
    expect(blockingOwnerQuestion('owner: which port?'), '');
    expect(blockingOwnerQuestion('Not Owner: which port?'), '');
  });

  test('a saved owner name replaces the default prefix', () {
    expect(blockingOwnerQuestion('Sam: which port?', ownerName: 'Sam'), 'which port?');
    expect(blockingOwnerQuestion('Owner: which port?', ownerName: 'Sam'), '');
    expect(blockingOwnerQuestion('S.m: which port?', ownerName: 'Sam'), '');
    expect(blockingOwnerQuestion('A.B: go?', ownerName: 'A.B'), 'go?');
  });

  test('the owner name comes from display preferences with a safe default', () {
    expect(crewOwnerNameFromPreferences({}), 'Owner');
    expect(crewOwnerNameFromPreferences({'owner_name': '  Sam '}), 'Sam');
    expect(crewOwnerNameFromPreferences({'owner_name': ''}), 'Owner');
    expect(crewOwnerNameFromPreferences({'owner_name': 'a:b'}), 'Owner');
    expect(crewOwnerNameFromPreferences({'owner_name': 'a\nb'}), 'Owner');
    expect(crewOwnerNameFromPreferences({'owner_name': 7}), 'Owner');
    expect(crewOwnerWaitStatus('Sam'), 'Auto stopped: waiting for Sam');
    expect(isCrewOwnerWaitStatus('Auto stopped: waiting for Sam'), isTrue);
    expect(isCrewOwnerWaitStatus('Paused'), isFalse);
  });

  test('begins once, armed at 9:59, exactly one stop at 10:00', () {
    wait.questionAsked('c1', 'q?');
    wait.questionAsked('c1', 'q?');
    expect(clock.timers, hasLength(1));
    clock.advanceTo(_nine59);
    expect(expired, isEmpty);
    expect(wait.isArmed('c1'), isTrue);
    clock.advanceTo(_ten);
    expect(expired, ['c1']);
    expect(wait.hasExpired('c1'), isTrue);
    expect(crewOwnerWaitStatus('Owner'), 'Auto stopped: waiting for Owner');
  });

  test('repeated or stale callbacks emit nothing', () {
    wait.questionAsked('c1', 'q?');
    clock.advanceTo(_ten);
    clock.advanceTo(_ten + const Duration(minutes: 5));
    clock.timers.first.fire();
    expect(expired, ['c1']);
  });

  test('an answer before expiry cancels without a stop', () {
    wait.questionAsked('c1', 'q?');
    expect(wait.ownerAnswered('c1'), OwnerAnswerEffect.cleared);
    clock.advanceTo(_ten);
    expect(expired, isEmpty);
    expect(wait.ownerAnswered('c1'), OwnerAnswerEffect.none);
  });

  test('an answer after expiry resumes once, and only once', () {
    wait.questionAsked('c1', 'q?');
    clock.advanceTo(_ten);
    expect(wait.ownerAnswered('c1'), OwnerAnswerEffect.resume);
    expect(wait.ownerAnswered('c1'), OwnerAnswerEffect.none);
    clock.advanceTo(_ten * 3);
    expect(expired, ['c1']);
  });

  test('a new blocking question replaces the deadline', () {
    wait.questionAsked('c1', 'first?');
    clock.advanceTo(const Duration(minutes: 6));
    wait.questionAsked('c1', 'second?');
    clock.advanceTo(const Duration(minutes: 10));
    expect(expired, isEmpty, reason: 'the old deadline is stale');
    clock.advanceTo(const Duration(minutes: 16));
    expect(expired, ['c1']);
  });

  test('Pause, Close, All done, replacement and dispose cancel it', () {
    for (final action in <String, void Function(CrewOwnerWait)>{
      'pause': (w) => w.reset('c1'),
      'close': (w) => w.reset('c1'),
      'all done': (w) => w.reset('c1'),
      'replaced': (w) => w.reset('c1'),
      'dispose': (w) => w.dispose(),
      'armed cancel': (w) => w.cancelArmed('c1'),
    }.entries) {
      final c = _Clock();
      final out = <String>[];
      final w = CrewOwnerWait(onExpired: out.add, scheduler: c.schedule);
      w.questionAsked('c1', 'q?');
      action.value(w);
      c.advanceTo(_ten);
      expect(out, isEmpty, reason: action.key);
      expect(w.isArmed('c1'), isFalse, reason: action.key);
    }
  });

  test('reset after expiry forgets the stop, so no later resume', () {
    wait.questionAsked('c1', 'q?');
    clock.advanceTo(_ten);
    wait.reset('c1');
    expect(wait.ownerAnswered('c1'), OwnerAnswerEffect.none);
  });

  test('crews are independent; one crew state serves both members', () {
    wait.questionAsked('c1', 'architect asks?');
    wait.questionAsked('c2', 'other?');
    wait.questionAsked('c1', 'architect asks?');
    wait.reset('c2');
    clock.advanceTo(_ten);
    expect(expired, ['c1']);
  });
}
