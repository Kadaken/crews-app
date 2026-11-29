// A question asked mid-work is still answerable after the turn ends.
//
// Asked for 2026-09-08 ("why is claude showing me all this text and sometimes
// with options to answer and then making it disappear... yes" to keeping
// them). Two separate things took the buttons away:
//
//   1. The bubble cleared its remembered question the moment the status
//      stopped being 'running'.
//   2. Even without that, the memory lived in the bubble's own State, and at
//      turn end the streaming placeholder is replaced by the saved message
//      with a real id -- a new ValueKey, a new State, nothing remembered.
//
// So the question is remembered per SESSION by the parent, and only the newest
// message may show it (the guard that stopped a twenty-minute-old "Yes" from
// still working).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('the question is remembered by the session, not the bubble', () {
    expect(
      source.contains('final _openQuestionBySession = <String, String>{};'),
      isTrue,
    );
    expect(source.contains('openQuestion: openQuestion,'), isTrue);
  });

  test('it is captured while the text is still live', () {
    expect(source.contains('final asked = questionInReply(content);'), isTrue);
    expect(
      source.contains(
        "if (asked.isNotEmpty) _openQuestionBySession[sessionId] = asked;",
      ),
      isTrue,
    );
  });

  test('the turn ending no longer clears it', () {
    // The old rule was `message.status != 'running'` -> forget. Only losing
    // newest, or being a user bubble, may clear it now.
    expect(source.contains("} else if (!widget.isNewest || isUser) {"), isTrue);
    expect(
      source.contains(
        "} else if (message.status != 'running') {\n      _liveQuestion = '';",
      ),
      isFalse,
      reason: 'the turn-end clear is back',
    );
  });

  test('a new bubble picks the question up from the session', () {
    expect(source.contains('answerable = widget.openQuestion;'), isTrue);
  });

  test('answering it puts the buttons away', () {
    final start = source.indexOf(
      'Future<void> _answerLiveQuestion(String answer)',
    );
    expect(start, greaterThan(0));
    final body = source.substring(start, start + 700);
    expect(body.contains('_openQuestionBySession.remove(sessionId)'), isTrue);
  });

  test('sending the next prompt clears it too', () {
    expect(
      source.contains(
        '// A new prompt answers, or replaces, whatever the last turn asked.',
      ),
      isTrue,
    );
  });

  test('only the newest message may still offer it', () {
    expect(
      source.contains(
        "} else if (widget.isNewest && !isUser && widget.openQuestion.isNotEmpty) {",
      ),
      isTrue,
    );
  });
}
