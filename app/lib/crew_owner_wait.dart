// BUILD 62: a crew that asked the owner a blocking question stops Auto after
// ten minutes of waiting. One cancellable one-shot deadline per waiting crew,
// keyed by the crew's stable Architect session id. No polling, no widget
// state: the crew session layer owns one of these and only feeds it the real
// lifecycle events it already has.
import 'dart:async';

const Duration kCrewOwnerWaitLimit = Duration(minutes: 10);
const String kCrewOwnerWaitStatusPrefix = 'Auto stopped: waiting for ';

/// The name an owner-directed question starts with. Stored in
/// display_preferences under [kCrewOwnerNameKey]; 'Owner' when unset.
const String kCrewOwnerNameKey = 'owner_name';
const String kCrewOwnerDefaultName = 'Owner';

/// The saved owner name, or [kCrewOwnerDefaultName] when it is missing,
/// blank, longer than 40 characters, or holds a colon or a line break.
String crewOwnerNameFromPreferences(Map<String, dynamic> preferences) {
  final raw = preferences[kCrewOwnerNameKey];
  final name = raw is String ? raw.trim() : '';
  if (name.isEmpty || name.length > 40 || name.contains(RegExp(r'[:\r\n]'))) {
    return kCrewOwnerDefaultName;
  }
  return name;
}

String crewOwnerWaitStatus(String ownerName) =>
    '$kCrewOwnerWaitStatusPrefix$ownerName';

bool isCrewOwnerWaitStatus(String? detail) =>
    detail != null && detail.startsWith(kCrewOwnerWaitStatusPrefix);

/// The established owner-directed form: a line that starts with the explicit
/// `<owner name>:` prefix (ordinary markdown tolerated: quote, bullet, bold) followed
/// by a nonempty question. Generic unlabelled questions are not the signal,
/// and neither is an explicitly NOT BLOCKING line or a bare "nothing".
/// Returns the question text, or '' when there is none.
String blockingOwnerQuestion(
  String reply, {
  String ownerName = kCrewOwnerDefaultName,
}) {
  final form = RegExp('^${RegExp.escape(ownerName)}:[ \\t]*(\\S.*)\$');
  var found = '';
  for (final raw in reply.split('\n')) {
    final line = raw
        .trim()
        .replaceAll('**', '')
        .replaceFirst(RegExp(r'^[>\-\*\s]+'), '');
    final match = form.firstMatch(line);
    if (match == null) continue;
    final text = match.group(1)!.trim();
    if (RegExp(r'^NOT BLOCKING\b').hasMatch(text)) continue;
    if (text.toLowerCase() == 'nothing') continue;
    found = text;
  }
  return found;
}

abstract interface class OwnerWaitTimer {
  void cancel();
}

typedef OwnerWaitScheduler =
    OwnerWaitTimer Function(Duration after, void Function() fire);

class _SystemOwnerWaitTimer implements OwnerWaitTimer {
  _SystemOwnerWaitTimer(Duration after, void Function() fire)
    : _timer = Timer(after, fire);
  final Timer _timer;
  @override
  void cancel() => _timer.cancel();
}

OwnerWaitTimer systemOwnerWaitScheduler(Duration after, void Function() fire) =>
    _SystemOwnerWaitTimer(after, fire);

enum OwnerAnswerEffect {
  /// The crew was not waiting.
  none,

  /// The wait was cancelled before the deadline; the run was never stopped.
  cleared,

  /// The deadline had already stopped Auto; the caller resumes the same run.
  resume,
}

class _Wait {
  _Wait(this.question);
  final String question;
  OwnerWaitTimer? timer;
  bool expired = false;
}

class CrewOwnerWait {
  CrewOwnerWait({
    required this.onExpired,
    this.scheduler = systemOwnerWaitScheduler,
    this.limit = kCrewOwnerWaitLimit,
  });

  /// Called once per deadline, at expiry, with the crew id.
  final void Function(String crewId) onExpired;
  final OwnerWaitScheduler scheduler;
  final Duration limit;
  final Map<String, _Wait> _waits = {};

  bool isArmed(String crewId) {
    final wait = _waits[crewId];
    return wait != null && !wait.expired;
  }

  bool hasExpired(String crewId) => _waits[crewId]?.expired == true;
  Iterable<String> get crewIds => _waits.keys.toList();

  /// A parsed blocking question from either member. The same question again
  /// (streaming repeats it) changes nothing; a different one replaces the
  /// deadline.
  void questionAsked(String crewId, String question) {
    if (question.isEmpty) return;
    final current = _waits[crewId];
    if (current != null && current.question == question) return;
    current?.timer?.cancel();
    final wait = _Wait(question);
    _waits[crewId] = wait;
    wait.timer = scheduler(limit, () {
      // A cancelled or replaced deadline must do nothing.
      if (!identical(_waits[crewId], wait) || wait.expired) return;
      wait.expired = true;
      wait.timer = null;
      onExpired(crewId);
    });
  }

  /// A real owner answer. Clears the wait; says whether to resume.
  OwnerAnswerEffect ownerAnswered(String crewId) {
    final wait = _waits.remove(crewId);
    if (wait == null) return OwnerAnswerEffect.none;
    wait.timer?.cancel();
    return wait.expired ? OwnerAnswerEffect.resume : OwnerAnswerEffect.cleared;
  }

  /// Cancel the running deadline only; an expired stop stays remembered so a
  /// later answer still resumes the run.
  void cancelArmed(String crewId) {
    final wait = _waits[crewId];
    if (wait == null || wait.expired) return;
    wait.timer?.cancel();
    _waits.remove(crewId);
  }

  /// Pause, Close, All done, Start, crew replacement: forget everything.
  void reset(String crewId) {
    _waits.remove(crewId)?.timer?.cancel();
  }

  void dispose() {
    for (final wait in _waits.values) {
      wait.timer?.cancel();
    }
    _waits.clear();
  }
}
