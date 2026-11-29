// A rhetorical, self-directed question buried mid-narration must not turn
// into Yes/No/Not now buttons.
//
// Reproduced 2026-09-08 from a real CodeOp turn's live streaming text. The
// screenshot report: "this is not a yes or no question." At the moment the
// buttons showed, the visible text was:
//   "Wrong conclusion earlier: the game exits by itself after 6.5 s with no
//   arguments. Re-running the relay test with that as the yardstick."
// -- no question in it at all. The buttons were stale, stuck there (by
// design -- they outlive the turn until a NEWER question replaces them, see
// answer_buttons_outlive_the_turn_test.dart) from two paragraphs earlier:
//   "The control changes the conclusion. Checking the baseline: how long
//   does the game live when simply launched?"
// That paragraph's OPENING sentence is narration, not a question, so the
// open-question guard -- which only ever checked the opening word of the
// whole candidate -- never saw the "how" that actually introduces the
// question, and let it through as answerable.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a question buried after narration in the same line', () {
    test('a colon-introduced rhetorical "how" question gets no buttons', () {
      expect(
        questionInReply(
          'The control changes the conclusion. Checking the baseline: how '
          'long does the game live when simply launched?',
        ),
        '',
      );
    });

    test('every open-question opener is caught after a colon, not just at '
        'the very start', () {
      for (final opener in const [
        'What',
        'Which',
        'Who',
        'Where',
        'When',
        'Why',
        'How',
      ]) {
        final reply =
            'Recording the run for later: $opener should this be '
            'read?';
        expect(questionInReply(reply), '', reason: reply);
      }
    });

    test('a genuine yes/no question after a colon still gets buttons', () {
      expect(
        questionInReply('One thing before I continue: publish it now?'),
        'One thing before I continue: publish it now?',
      );
    });

    test('a decimal or a ratio is never mistaken for a clause break', () {
      // "6.5" and "2:1" must not split -- there is no whitespace after
      // either punctuation mark.
      expect(
        questionInReply(
          'It exits after 6.5 s either way, at a ratio of about 2:1 versus '
          'the relay. Ready to move on?',
        ),
        'It exits after 6.5 s either way, at a ratio of about 2:1 versus '
        'the relay. Ready to move on?',
      );
    });

    test('the full sentence still travels with the answer, not just the '
        'trailing clause', () {
      const reply = 'Two options here: keep the probe, or drop it entirely?';
      final asked = questionInReply(reply);
      expect(asked, reply);
      expect(answerChoicesFor(asked).length, 2);
    });
  });

  group('the exact reported turn, streamed paragraph by paragraph', () {
    // Each entry is one paragraph of the real reply, in the order it
    // actually streamed. `expectQuestion` is what questionInReply must
    // return once THIS paragraph is the newest line seen.
    const paragraphs = [
      (
        text:
            'Launching now — Open Frontier will appear on your screen for '
            'about 10 seconds, then close itself.',
        expectQuestion: '',
      ),
      (
        text:
            'Informative: it connected, Godot booted fully on the GPU, '
            'then quit cleanly. Running the control — same relay, without '
            'the embed flag.',
        expectQuestion: '',
      ),
      (
        text:
            'The control changes the conclusion. Checking the baseline: '
            'how long does the game live when simply launched?',
        expectQuestion: '', // the bug: this used to answer ''
      ),
      (
        text:
            'Wrong conclusion earlier: the game exits by itself after '
            '6.5 s with no arguments. Re-running the relay test with that '
            'as the yardstick.',
        expectQuestion: '',
      ),
    ];

    test('no paragraph in this turn offers buttons before the real question '
        'arrives', () {
      var acc = '';
      for (final p in paragraphs) {
        acc = acc.isEmpty ? p.text : '$acc\n\n${p.text}';
        expect(questionInReply(acc), p.expectQuestion, reason: p.text);
      }
    });
  });
}
