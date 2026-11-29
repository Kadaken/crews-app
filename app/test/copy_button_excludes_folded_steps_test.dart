// "I pressed the copy button and it took EVERY single output, 12 things
// hidden and 26 steps. Totally inefficient for copy and paste."
//
// The bubble shows only the current reply once earlier turns have folded
// behind "said N things before this" (`bodyContent`, computed from
// `foldRepeatedAnswers`/`liveNarration` -- see live_narration_folds_test.dart
// for that logic itself). Every Copy button in the bubble was wired to
// `rawContent` instead -- the UNFOLDED text, i.e. everything ever written
// into this message, not what is actually shown as "the reply". A message
// with 26 steps folded into it copied all 26, thousands of characters the
// user never asked for and could not paste anywhere useful.
//
// This is source-shape only, the same way `_queueButtonTests` in
// widget_test.dart is: the real bubble needs a live bridge and a folded
// multi-turn message to click through, which the pure fold logic already
// covers on its own (live_narration_folds_test.dart). What this checks is
// the wiring: every clipboard write in the message bubble uses the folded,
// on-screen text, never the raw unfolded one.
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  test('every Copy button in the message bubble copies what is shown, '
      'not the raw unfolded turn', () {
    final source = File('lib/main.dart').readAsStringSync();
    final bubbleStart = source.indexOf('class _MessageBubbleState');
    final bubbleEnd = source.indexOf(
      '\nclass ',
      bubbleStart + 'class _MessageBubbleState'.length,
    );
    final bubble = source.substring(bubbleStart, bubbleEnd);

    expect(
      bubble.contains('ClipboardData(text: rawContent)'),
      isFalse,
      reason:
          'a Copy button is still wired to the raw unfolded turn text, '
          'which includes every folded-away earlier step',
    );
    final copyCalls = RegExp(
      r'ClipboardData\(text: (\w+)\)',
    ).allMatches(bubble).map((m) => m.group(1)).toList();
    expect(copyCalls, isNotEmpty, reason: 'no Copy button found to check');
    for (final variable in copyCalls) {
      expect(
        variable,
        'bodyContent',
        reason:
            'a Copy button copies $variable instead of the folded, '
            'on-screen bodyContent',
      );
    }
  });
}
