// Clickable answers for a question the agent asked. Every case here is a real
// question taken from this machine's transcripts, not an invented one.
//
// Measured before the change: the old rule offered buttons on 45 of 121 real
// questions (37%). After: 106 (87%).
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('finding the question', () {
    test('a labelled question is not mistaken for an open one', () {
      // The single biggest miss: the label starts with "What", so the guard
      // that throws away open questions threw away 18 yes/no questions.
      expect(
        questionInReply('**What I need from you:** want me to publish beta+6?'),
        'want me to publish beta+6?',
      );
      expect(
        questionInReply('You: Start the Windows build now?'),
        'Start the Windows build now?',
      );
      expect(
        questionInReply('**What I need from you — one question:** dig in now?'),
        'dig in now?',
      );
    });

    test('a plain yes-or-no question no longer needs an approved opener', () {
      expect(
        questionInReply('Publish the two packages now?'),
        'Publish the two packages now?',
      );
      expect(
        questionInReply('Leave it as Kadaken\\CodeOp?'),
        'Leave it as Kadaken\\CodeOp?',
      );
    });

    test('an either/or question counts however it opens', () {
      expect(
        questionInReply('Finish the sidebar icons first, or start the audit?'),
        'Finish the sidebar icons first, or start the audit?',
      );
    });

    test('a question with one line of context after it is still found', () {
      // Real reply: the question sits in the You: block with one line of
      // context after it. Looking only at the very last line found no question
      // and offered no buttons, so a real question could not be clicked. The
      // label is exact where a backwards search for '?' was not -- that
      // re-armed questions the same reply had already answered.
      const reply =
          'You: Watching the game inside CodeOp, or playing it in there?\n'
          'Watching I can build; playing it inside the window is not possible.';
      expect(
        questionInReply(reply),
        'Watching the game inside CodeOp, or playing it in there?',
      );
      expect(answerChoicesFor(questionInReply(reply)).length, 2);
    });

    test('prose that merely ends a few lines down is still not a question', () {
      expect(
        questionInReply('The build finished.\nAll good.\nNothing left.'),
        '',
      );
    });

    test('a genuinely open question still gets nothing', () {
      expect(questionInReply('What should I call it?'), '');
      expect(questionInReply('Which do you want?'), '');
      expect(questionInReply('Which is it?'), '');
      expect(questionInReply('How should this behave?'), '');
    });

    test('a statement gets nothing', () {
      expect(questionInReply('Done. Both packages built.'), '');
      expect(questionInReply(''), '');
    });

    test('only the last line is the question', () {
      expect(
        questionInReply('I found three faults.\nFixed them.\nBuild it now?'),
        'Build it now?',
      );
    });
  });

  group('the buttons offered', () {
    test('a real choice never falls back to yes/no', () {
      // The reported one. Yes answered neither half of it.
      expect(
        answerChoicesFor(
          'Want me to build that check tonight, or get you '
          'back to testing with Robin first?',
        ),
        [
          'Build that check tonight',
          'Get you back to testing with Robin first',
        ],
      );
      expect(
        answerChoicesFor(
          'Finish the sidebar icons first, or start the '
          'Explorer audit now?',
        ),
        ['Finish the sidebar icons first', 'Start the Explorer audit now'],
      );
    });

    test('every option loses its question wording, not just the first', () {
      // "Should the list offer your installed games, or do you want to name
      // the set yourself?" produced two buttons that were THEMSELVES
      // questions: "Should the list offer your…" and "Do you want to name the
      // set…". Reported: "they should also be answers, not questions."
      const reply =
          'You: Should the list offer your installed games plus '
          'existing projects, or do you want to name the set yourself?';
      final choices = answerChoicesFor(questionInReply(reply));
      expect(choices.length, 2);
      for (final choice in choices) {
        final lower = choice.toLowerCase();
        expect(lower.startsWith('should '), isFalse, reason: choice);
        expect(lower.startsWith('do you '), isFalse, reason: choice);
      }
      expect(choices.first.startsWith('List offer'), isTrue);
      expect(choices.last, 'Name the set yourself');
    });

    test('a long option is shortened for the button, not for the answer', () {
      const choice = 'Hold the release until Windows can do video properly';
      expect(answerChoiceLabel(choice).length <= 35, isTrue);
      expect(answerChoiceLabel(choice).endsWith('\u2026'), isTrue);
      // The button shows less; the answer sent is still the whole thing.
      expect(answerChoiceLabel(choice) == choice, isFalse);
      expect(answerChoiceLabel('Yes'), 'Yes');
    });

    test('a comma list of short options becomes one button each', () {
      expect(answerChoicesFor('better, same, or worse?'), [
        'Better',
        'Same',
        'Worse',
      ]);
    });

    test('a comma inside one long option does not shred it', () {
      final choices = answerChoicesFor(
        'Cut the build now, which also pulls in the audio work, or hold until '
        'they finish?',
      );
      expect(choices.length, 2);
      expect(choices.first.contains('which also pulls in'), isTrue);
    });

    test('an ordinary question gets yes, no, not now', () {
      expect(answerChoicesFor('want me to publish beta+6?'), [
        'Yes',
        'No',
        'Not now',
      ]);
    });

    test('"yes or no" asked outright is not read as two named options', () {
      expect(answerChoicesFor('yes or no on restarting your chat server?'), [
        'Yes',
        'No',
        'Not now',
      ]);
    });
  });

  group('what gets sent', () {
    test('the answer carries the question it answers', () {
      // A bare "yes" landing later says nothing about what it agreed to.
      expect(
        answerWithQuestion('Publish the two packages now?', 'Yes'),
        'Answering "Publish the two packages now?" — Yes',
      );
    });

    test('no question means the answer is sent as typed', () {
      expect(answerWithQuestion('', 'Yes'), 'Yes');
    });

    test('an empty answer sends nothing', () {
      expect(answerWithQuestion('Publish now?', '   '), '');
    });
  });
}
