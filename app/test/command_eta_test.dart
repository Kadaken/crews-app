// A countdown for a long command, from that command's own past runs.
//
// Asked: "obviously it gives me an ETA for a Windows build, so it knows how
// long it'll take. Is that just an estimate?" The turn-level bar was an
// estimate -- it compares a turn to other turns and knows nothing about
// builds. This is a measurement of the same command's previous runs.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final started = DateTime(2026, 9, 1, 12, 0, 0);
  const expected = Duration(minutes: 5);
  final eta = CommandEta(
    command: 'flutter build linux --release',
    expected: expected,
    startedAt: started,
  );

  test('it counts down in real time', () {
    expect(eta.labelAt(started.add(const Duration(minutes: 1))), '4:00 left');
    expect(
      eta.labelAt(started.add(const Duration(minutes: 4, seconds: 30))),
      '0:30 left',
    );
  });

  test('the bar fills toward the measured time', () {
    expect(eta.fractionAt(started), 0.0);
    expect(
      eta.fractionAt(started.add(const Duration(minutes: 2, seconds: 30))),
      0.5,
    );
    expect(eta.fractionAt(started.add(expected)), 1.0);
  });

  test('it never overfills, however long it runs', () {
    expect(eta.fractionAt(started.add(const Duration(hours: 2))), 1.0);
  });

  test('past the measured time it says so rather than sitting silent', () {
    // A bar at full saying nothing is how a finished build and a hung one
    // look identical -- the thing this exists to answer.
    expect(eta.labelAt(started.add(expected)), 'due now');
    expect(
      eta.labelAt(started.add(const Duration(minutes: 8))),
      'over by 3:00',
    );
  });
}
