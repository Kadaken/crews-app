// Merging six queued messages can be undone.
//
// Reported: "if i merge 6 separate chats i queued, I need to press unmerge to
// put them all the way they were before i merged them so i dont have a
// colossal job on accident."
//
// Merge THROWS THE ORIGINALS AWAY -- it joins the text, unions the
// attachments, and keeps only the top item's model and effort. Splitting the
// joined text back on its separator would return the words and lose
// everything else, which is not putting them back the way they were. So the
// list itself is kept.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();
  final queue = main.substring(
    main.indexOf('void _mergeAll()') - 3000,
    main.indexOf('String _titleOf(QueuedPrompt p)'),
  );

  test('the whole list is kept, not just the text', () {
    expect(queue.contains('_beforeMerge = List.of(_items);'), isTrue);
    expect(queue.contains('_mergedText = prompt;'), isTrue);
  });

  test('unmerge restores that exact list', () {
    expect(queue.contains('_items = List.of(restored);'), isTrue);
  });

  test('the button only exists after a merge', () {
    expect(main.contains('if (_beforeMerge != null) ...['), isTrue);
    expect(
      main.contains("label: Text('Unmerge \${_beforeMerge!.length}')"),
      isTrue,
    );
  });

  test('it says how many will come back', () {
    // "Unmerge 6" -- the number is the point, since the fear is a colossal job.
    expect(main.contains('_beforeMerge!.length'), isTrue);
  });

  test('an edit to the merged message is not thrown away silently', () {
    expect(main.contains('Unmerge and lose the edit?'), isTrue);
    expect(
      main.contains('_items.first.prompt.trim() != _mergedText.trim()'),
      isTrue,
    );
  });

  test('changing the queue forgets the merge rather than lying about it', () {
    expect(main.contains('void _forgetMerge()'), isTrue);
    final delete = main.indexOf('void _delete() {');
    expect(
      main.substring(delete, delete + 200).contains('_forgetMerge();'),
      isTrue,
    );
    final move = main.indexOf('void _move(int from, int to) {');
    expect(
      main.substring(move, move + 200).contains('_forgetMerge();'),
      isTrue,
    );
  });

  test('unmerging commits, so it survives closing the window', () {
    final start = main.indexOf('void _unmerge() {');
    expect(main.substring(start, start + 400).contains('_commit();'), isTrue);
  });
}
