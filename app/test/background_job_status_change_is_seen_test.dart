// A background job's status change must not be mistaken for "nothing
// changed" -- the exact bug behind a screenshot report: "codeop-4.AppImage
// -- still running - 16h 50m" showing on screen five hours after the
// bridge itself had already corrected the job to "ended".
//
// The 2-second poll behind the background-jobs bar only calls setState when
// `sameBackgroundJobs` says the new poll differs from what is on screen.
// The old check compared only `id` -- and a job's id never changes when its
// status does, so the poll kept fetching the corrected job every two
// seconds and the comparison kept calling it identical to the stale one
// already on screen.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

BackgroundJob _job({
  String id = 'job-1',
  String title = 'codeop-4.AppImage',
  String note = 'started by the agent and still running',
  bool ended = false,
}) => BackgroundJob(
  id: id,
  sourceSessionId: 'sess-1',
  title: title,
  note: note,
  ended: ended,
);

void main() {
  group('sameBackgroundJob', () {
    test('identical jobs are the same', () {
      expect(sameBackgroundJob(_job(), _job()), isTrue);
    });

    test('a job that finished is NOT the same as its own running self', () {
      // This is the exact transition the bar exists to show, and the exact
      // one the id-only check could never see.
      final running = _job();
      final ended = _job(
        note: 'Crews lost track of this and never updated it again.',
        ended: true,
      );
      expect(sameBackgroundJob(running, ended), isFalse);
    });

    test('the note updating alone, with status unchanged, still counts', () {
      expect(
        sameBackgroundJob(_job(note: 'first'), _job(note: 'second')),
        isFalse,
      );
    });
  });

  group('sameBackgroundJobs (the map the poll actually compares)', () {
    test('a lone job silently finishing is detected', () {
      final before = {
        'sess-1': [_job()],
      };
      final after = {
        'sess-1': [_job(ended: true, note: 'ended after 3m')],
      };
      expect(
        sameBackgroundJobs(before, after),
        isFalse,
        reason: 'the bar would never have updated for this poll',
      );
    });

    test('truly nothing changed skips a rebuild', () {
      final a = {
        'sess-1': [_job()],
      };
      final b = {
        'sess-1': [_job()],
      };
      expect(sameBackgroundJobs(a, b), isTrue);
    });

    test('a session gaining a second job is detected', () {
      final before = {
        'sess-1': [_job(id: 'a')],
      };
      final after = {
        'sess-1': [_job(id: 'a'), _job(id: 'b', title: 'linux build')],
      };
      expect(sameBackgroundJobs(before, after), isFalse);
    });
  });
}
