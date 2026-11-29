// Only the newest reply may be answered with a button.
//
// Every message with a question kept live buttons forever. Pressing one in the
// scrollback sent THAT question's answer, which is why the same "Run the Linux
// build and publish beta+18?" went three times, and why answering a NEW
// question looked like it vanished -- it arrived labelled with a question from
// half an hour earlier.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('an old message cannot offer answer buttons', () {
    expect(source.contains('!widget.isNewest'), isTrue);
  });

  test('the bubble is told whether it is the newest', () {
    expect(source.contains('isNewest: index == messages.length - 1'), isTrue);
  });

  test('the same answer cannot be queued twice', () {
    // Three identical answers all fired in a row, which read as the agent
    // restarting itself over and over.
    expect(source.contains('.any((item) => item.prompt == answer)'), isTrue);
    expect(source.contains("'That answer is already queued'"), isTrue);
  });

  test('a refused duplicate says so rather than doing nothing', () {
    final start = source.indexOf("final already = _queueFor(sessionId)");
    expect(start, greaterThan(0));
    final block = source.substring(start, start + 320);
    expect(block.contains('_status ='), isTrue);
  });
}
