// Real choices are stacked and lettered; yes/no stays in a row.
//
// Reported: "if we have multiple choices they should be listed, not in a
// series next to each other, that way I can read the full answer. They should
// also have numbers next to them or letters like a multiple choice question's
// answers would have."
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('real choices are stacked, not laid side by side', () {
    // Side by side each was cut to fit and unreadable.
    expect(source.contains('_letteredButton('), isTrue);
    final start = source.indexOf('final isPlainYesNo =');
    expect(start, greaterThan(0));
    final block = source.substring(start, start + 700);
    expect(block.contains('return Column('), isTrue);
  });

  test('each stacked choice carries a letter', () {
    expect(source.contains('String.fromCharCode(65 + i)'), isTrue);
  });

  test('a stacked choice is full width so nothing is truncated', () {
    final start = source.indexOf('Widget _letteredButton(');
    final block = source.substring(start, start + 1500);
    expect(block.contains('width: double.infinity'), isTrue);
    expect(block.contains('Expanded('), isTrue);
  });

  test('yes / no / not now stays in a row', () {
    // Three short words stacked wastes the height.
    expect(
      source.contains(
        "choices.length == 3 && choices.first == 'Yes' && choices[1] == 'No'",
      ),
      isTrue,
    );
  });
}
