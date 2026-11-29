// A quiet turn says what it waits on and when it will be stopped.
//
// Reported after sixteen minutes of a red "longer than usual" bar: "to me I'm
// still in limbo. Is it stuck? Is it working? That's the exact thing I want
// Crews to avoid for the user."
//
// It was working -- waiting on a delegated agent -- and nothing on screen said
// so. Worse, the bar was red, which said "fault" about something normal. The
// bridge had been sending a stall event with the background count and the app
// dropped it entirely.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('waiting on a helper', () {
    const quiet = TurnQuiet(
      idle: Duration(minutes: 16),
      deadline: Duration(minutes: 30),
      backgroundPending: 1,
    );

    test('says a helper is running, so silence is explained', () {
      final label = turnQuietLabel(quiet);
      expect(label.contains('Waiting on a helper'), isTrue);
      expect(label.contains('16:00'), isTrue);
    });

    test('says when it will be stopped, so nothing is open-ended', () {
      // The whole point: never having to guess whether this can go on forever.
      expect(turnQuietLabel(quiet).contains('14:00'), isTrue);
    });

    test('is never coloured as a fault, however long it takes', () {
      // Sixteen minutes of a delegated build is normal work.
      expect(turnQuietIsWorrying(quiet), isFalse);
      expect(
        turnQuietIsWorrying(
          const TurnQuiet(
            idle: Duration(minutes: 29),
            deadline: Duration(minutes: 30),
            backgroundPending: 2,
          ),
        ),
        isFalse,
      );
    });

    test('counts more than one helper properly', () {
      final label = turnQuietLabel(
        const TurnQuiet(
          idle: Duration(minutes: 2),
          deadline: Duration(minutes: 30),
          backgroundPending: 3,
        ),
      );
      expect(label.contains('3 helpers'), isTrue);
    });
  });

  group('quiet with nothing running', () {
    test('names what it is blocked on when it knows', () {
      final label = turnQuietLabel(
        const TurnQuiet(
          idle: Duration(minutes: 3),
          deadline: Duration(minutes: 10),
          waitingOn: 'Bash: flutter build linux --release',
        ),
      );
      expect(label.contains('Quiet 3:00'), isTrue);
      expect(label.contains('flutter build'), isTrue);
      expect(label.contains('7:00'), isTrue);
    });

    test('stays calm early and turns worrying near the deadline', () {
      const early = TurnQuiet(
        idle: Duration(minutes: 2),
        deadline: Duration(minutes: 10),
      );
      const late = TurnQuiet(
        idle: Duration(minutes: 8),
        deadline: Duration(minutes: 10),
      );
      expect(turnQuietIsWorrying(early), isFalse);
      expect(turnQuietIsWorrying(late), isTrue);
    });

    test('past the deadline it says so rather than counting backwards', () {
      final label = turnQuietLabel(
        const TurnQuiet(
          idle: Duration(minutes: 11),
          deadline: Duration(minutes: 10),
        ),
      );
      expect(label.contains('stopping it now'), isTrue);
      expect(label.contains('-'), isFalse);
    });
  });

  test('a running command is not silence, and never goes red', () {
    // An ssh into a build machine produces nothing for twenty minutes and that
    // is the command working. Red on that means red means nothing.
    const blocked = TurnQuiet(
      idle: Duration(minutes: 18),
      deadline: Duration(minutes: 20),
      waitingOn: 'Bash: ssh -p 2222 win11build',
    );
    expect(turnQuietIsWorrying(blocked), isFalse);
  });

  test('silence with nothing running still goes red near the deadline', () {
    const nothing = TurnQuiet(
      idle: Duration(minutes: 18),
      deadline: Duration(minutes: 20),
    );
    expect(turnQuietIsWorrying(nothing), isTrue);
  });

  test('there is always a deadline, so forever is not a state', () {
    // The bridge kills a silent turn at 10 minutes with nothing running, and
    // at 30 with a helper going. Both ceilings exist; neither is optional.
    const withHelper = TurnQuiet(
      idle: Duration(minutes: 1),
      deadline: Duration(minutes: 30),
      backgroundPending: 1,
    );
    const alone = TurnQuiet(
      idle: Duration(minutes: 1),
      deadline: Duration(minutes: 10),
    );
    expect(withHelper.deadline, greaterThan(Duration.zero));
    expect(alone.deadline, greaterThan(Duration.zero));
    expect(withHelper.left, const Duration(minutes: 29));
  });
}
