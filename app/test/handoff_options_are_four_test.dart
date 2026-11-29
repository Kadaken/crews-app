// The handoff settings ask four questions, not eight.
//
// Audited 2026-09-08. Two of the eight controls were read by nothing: the
// "show manual Hand Off at context __%" box (the button appears at 100% of
// context, which is fixed in code) and "show Hand Off after compaction". Three
// more were one question split across three controls — a mode picker, then a
// second control to say what the mode meant.
//
// What is left: who takes over, two switches, and the note-file update that
// lives in the Memory card.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('the dead pair is gone, wiring included', () {
    for (final gone in [
      'manual_button_threshold',
      'manual_button_after_compact',
      '_manualThreshold',
      '_manualButtonAfterCompact',
      // The titles, as CONTROLS. The words themselves still appear in the
      // comment that records why they went, which is worth keeping.
      "title: 'Show manual Hand Off at context'",
      "title: 'Show Hand Off after compaction'",
    ]) {
      expect(main.contains(gone), isFalse, reason: '$gone survived');
    }
  });

  test('one control answers who takes over', () {
    expect(main.contains("title: 'Who takes over'"), isTrue);
    expect(main.contains('var _handoffTarget'), isTrue);
    // The separate mode picker and its follow-up dropdown are gone.
    expect(main.contains('_handoffMode'), isFalse);
    expect(main.contains("title: 'Fixed client'"), isFalse);
  });

  test('naming a client still saves as the fixed mode the bridge reads', () {
    // The bridge is unchanged: mode + fixed_agent. Only the question is.
    expect(main.contains("'sequence' => 'sequence',"), isTrue);
    expect(main.contains("_ => 'fixed',"), isTrue);
    expect(
      main.contains("'fixed_agent': _agentKeys.contains(_handoffTarget)"),
      isTrue,
    );
  });

  test('the rotation list only appears when a rotation is chosen', () {
    expect(main.contains("if (_handoffTarget == 'sequence') ...["), isTrue);
    expect(main.contains("labelText: 'Rotation order'"), isTrue);
  });

  test('the two switches that do something are still there', () {
    expect(
      main.contains("title: 'Prefer cheaper continuation models'"),
      isTrue,
    );
    expect(
      main.contains("title: 'Automatically deploy staged handoffs'"),
      isTrue,
    );
  });
}
