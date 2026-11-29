// The five blocks are rendered AS blocks, not as sentences that happen to
// begin with a word and a colon.
//
// Reported: "the words are separated enough, perhaps we need an underline or
// bigger text, or it be under the subject word... it just doesn't feel right."
// They read as one grey paragraph because nothing marked them as headings.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every block in the shape is recognised', () {
    for (final label in const ['Complete', 'Found', 'Next', 'Suggest', 'You']) {
      expect(replyBlockLabel('$label: something'), label);
    }
  });

  test('bold and bare both count', () {
    // Agents write it both ways and both must render the same.
    expect(replyBlockLabel('**Complete:** done'), 'Complete');
    expect(replyBlockLabel('Complete: done'), 'Complete');
  });

  test('ordinary prose is left alone', () {
    expect(replyBlockLabel('The build finished at last.'), '');
    expect(replyBlockLabel('Nothing: this is not a block'), '');
    expect(replyBlockLabel(''), '');
  });

  test('a word that merely starts the same is not a block', () {
    expect(replyBlockLabel('Completed the build'), '');
    expect(replyBlockLabel('Younger than the other one'), '');
  });

  test('the body is what follows the label', () {
    expect(replyBlockBody('Complete: made three files'), 'made three files');
    expect(
      replyBlockBody('**Complete:** made three files'),
      'made three files',
    );
    expect(replyBlockBody('You: nothing'), 'nothing');
  });

  test('prose keeps its whole text as the body', () {
    const line = 'The build finished at last.';
    expect(replyBlockBody(line), line);
  });
}
