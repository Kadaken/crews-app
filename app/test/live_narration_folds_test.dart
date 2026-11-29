// A running turn shows what it is saying NOW, not everything it has said.
//
// Reported with nine multi-line notes filling the screen on a seventeen-minute
// turn: "this is not the correct sentence structure I get from the terminal
// chat... it's not concise and its jargony plus theres no headers."
//
// A FINISHED turn already folded them away behind "said N things while
// working". A running one pasted every one into the transcript, because
// `isLargeAssistantTurn` deliberately skips a message whose status is running.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('one thing said is left exactly as it is', () {
    final split = liveNarration('Fixed the thing.');
    expect(split.earlier, isEmpty);
    expect(split.current, 'Fixed the thing.');
  });

  test('the newest thing stays visible, the rest fold', () {
    final split = liveNarration('one\n\ntwo\n\nthree');
    expect(split.earlier, ['one', 'two']);
    expect(split.current, 'three');
  });

  test('nothing is dropped', () {
    final split = liveNarration('a\n\nb\n\nc\n\nd');
    expect([...split.earlier, split.current], ['a', 'b', 'c', 'd']);
  });

  test('blank runs and stray whitespace do not make phantom notes', () {
    final split = liveNarration('one\n\n\n  \n\ntwo');
    expect(split.earlier, ['one']);
    expect(split.current, 'two');
  });

  test('an empty reply folds nothing', () {
    final split = liveNarration('');
    expect(split.earlier, isEmpty);
    expect(split.current, '');
  });

  test('a running turn folds live, a finished one folds its repeats', () {
    expect(main.contains("? liveNarration(rawContent)"), isTrue);
    expect(main.contains(": foldRepeatedAnswers(rawContent)"), isTrue);
    // A user message is never folded.
    expect(main.contains("final live = isUser"), isTrue);
  });

  _repeatedAnswers();

  test('the fold is reachable, not a silent truncation', () {
    expect(main.contains("'said 1 thing before this'"), isTrue);
    expect(main.contains('things '), isTrue);
    expect(main.contains('if (_showProgress)'), isTrue);
  });
}

// A finished reply that contains SIX answers shows one.
//
// Reported with a screenshot that could not contain it: "this wall of text is
// three times longer than i can screen shot WHAT THE FUCK???" One assistant
// message, 5,257 characters, six complete Complete/Found/Next/You answers, all
// drawn into the transcript.
//
// The agent is already told a progress note is one line and never uses the
// blocks. It did it anyway. Asking harder has been tried; this does not ask.
void _repeatedAnswers() {
  test('one answer is left exactly as it is', () {
    const reply = 'Complete: did the thing\n\nNext: nothing\n\nYou: nothing';
    final split = foldRepeatedAnswers(reply);
    expect(split.earlier, isEmpty);
    expect(split.current, reply);
  });

  test('twenty-five notes and then an answer shows the answer', () {
    // The reported turn: note after note after note, and the reply at the
    // bottom. "It's TOO MUCH, too much jargon and pointless crap, I don't even
    // know where to begin or where to stop."
    final reply =
        '${List.generate(25, (i) => 'Now doing step $i with kSomeIdentifier').join('\n\n')}'
        '\n\nComplete: built it\n\nNext: shipping\n\nYou: nothing';
    final split = foldRepeatedAnswers(reply);
    expect(split.current.startsWith('Complete: built it'), isTrue);
    expect(split.earlier.length, 25);
  });

  test('six answers show the last one', () {
    final reply = List.generate(
      6,
      (i) => 'Complete: step $i\nFound: x\nNext: y\nYou: nothing',
    ).join('\n\n');
    final split = foldRepeatedAnswers(reply);
    expect(split.current.startsWith('Complete: step 5'), isTrue);
    expect(split.earlier.length, greaterThanOrEqualTo(5));
  });

  test('nothing is dropped', () {
    final reply = 'Complete: one\n\nComplete: two\n\nComplete: three';
    final split = foldRepeatedAnswers(reply);
    expect([...split.earlier, split.current].join(' '), contains('one'));
    expect([...split.earlier, split.current].join(' '), contains('two'));
    expect(split.current, contains('three'));
  });

  test('a bolded Complete is still an answer', () {
    final reply = '**Complete:** one\n\n**Complete:** two';
    expect(foldRepeatedAnswers(reply).current, contains('two'));
  });

  test('an ordinary multi-paragraph reply is untouched', () {
    const reply =
        'Complete: fixed it\n\nIt was the parser, not the reader.\n\n'
        'Next: shipping\n\nYou: nothing';
    final split = foldRepeatedAnswers(reply);
    expect(split.earlier, isEmpty);
    expect(split.current, reply);
  });

  test('a reply with no blocks at all is untouched', () {
    const reply = 'one paragraph\n\nand another';
    final split = foldRepeatedAnswers(reply);
    expect(split.earlier, isEmpty);
    expect(split.current, reply);
  });
}
