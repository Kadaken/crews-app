// There is no bar that compares this turn to other turns.
//
// One existed: it filled toward the length most turns in the same conversation
// take, and warned past the point only one in ten exceeded. Both figures were
// real, but what they measured was OTHER work — so it drew a moving bar on
// every single turn, including ones with nothing to measure.
//
// Asked for after watching it: "maybe that loading bar should ONLY appear when
// I'm working on something that's measurable, not EVERY turn."
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final logic = File('lib/logic.dart').readAsStringSync();
  final main = File('lib/main.dart').readAsStringSync();

  test('the comparison bar is gone, not merely unused', () {
    for (final name in const [
      'TurnPace',
      'turnPaceFrom',
      'turnProgressFraction',
      'turnIsOverrunning',
    ]) {
      expect(main.contains(name), isFalse, reason: '$name still wired in');
    }
  });

  test('the reason it was removed is written where it lived', () {
    // So the next person with this good idea reads why it was refused.
    expect(logic.contains('REMOVED ON PURPOSE'), isTrue);
    expect(logic.contains('not EVERY turn'), isTrue);
  });

  test('a bar is drawn only when something real backs it', () {
    // Three sources, all measured: a command timed against its own past runs,
    // files changing on disk, or silence with a real deadline.
    expect(
      main.contains(
        'if (!_working || (movingFiles == null && quiet == null && eta == null))',
      ),
      isTrue,
    );
  });

  test('the measured sources still exist', () {
    for (final name in const ['CommandEta', 'FilesChanging', 'TurnQuiet']) {
      expect(logic.contains(name), isTrue, reason: '$name was lost');
    }
  });
}
