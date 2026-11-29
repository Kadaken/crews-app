// "I see the split option, and when pressing it I simply get the split
// symbol in the chat I split, didn't really call for a new one."
//
// Right-click > Split used to only mark the tab pending and print a
// status-bar line telling him to click a DIFFERENT tab -- the only
// instruction lived in that easy-to-miss line, with no visible list of
// what to click. Source-shape only: the real flow needs a live bridge and
// two open tabs to click through, the same reason _queueButtonTests in
// widget_test.dart reads the source instead of pumping it.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();
  final start = source.indexOf('Future<void> _startSplitFromTab');
  final body = source.substring(start, start + 3000);

  test('choosing Split shows the other open tabs directly, not a status '
      'line asking him to already know where to click', () {
    expect(
      body.contains("showDialog<String>"),
      isTrue,
      reason: 'Split must open a picker, not just set pending state',
    );
    expect(body.contains('Split with'), isTrue);
  });

  test('picking a tab in the dialog completes the pair immediately', () {
    expect(body.contains('_completeSplitSelection(sourceId, chosen)'), isTrue);
  });

  test('the old silent two-step status line is gone', () {
    expect(
      body.contains("'Select another open tab for split'"),
      isFalse,
      reason: 'the instruction that used to hide in the status bar is back',
    );
  });
}
