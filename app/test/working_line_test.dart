// What the Working line says while a turn runs.
//
// Reported: "Claude in Crews isn't telling me what's going on, it just says ran
// a command and working. There has to be a smarter way to do this."
//
// There was. Claude keeps a running to-do list and rewrites it as it works.
// Crews had been capturing that for a while and showing it nowhere but a
// 132-pixel status chip, while the line above the timer said "Ran a command"
// for minutes at a time.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the agent says what it is doing', () {
    test('the plan names the actual work, not the tool', () {
      final plan = [
        PlanStep(text: 'Fix the encoder property name', state: 'done'),
        PlanStep(text: 'Build the Windows package', state: 'doing'),
        PlanStep(text: 'Publish beta+16', state: 'todo'),
      ];
      expect(planProgressLabel(plan), 'Step 2 of 3: Build the Windows package');
    });

    test('with nothing in flight it still says how far along', () {
      final plan = [
        PlanStep(text: 'One', state: 'done'),
        PlanStep(text: 'Two', state: 'done'),
        PlanStep(text: 'Three', state: 'todo'),
      ];
      expect(planProgressLabel(plan), '2 of 3 done');
    });

    test('a finished plan says so', () {
      final plan = [
        PlanStep(text: 'One', state: 'done'),
        PlanStep(text: 'Two', state: 'done'),
      ];
      expect(planProgressLabel(plan), 'All 2 done');
    });

    test('no plan means no plan text, never a placeholder', () {
      expect(planProgressLabel(const []), '');
    });
  });

  group('the command survives to the Working line', () {
    test('a work-log row shows the command, not the tool name', () {
      // The reported symptom: "Ran a command" where the command was known.
      final withCommand = WorkLogEntry(
        id: 'x',
        type: 'tool',
        tag: 'tool',
        filePath: '',
        command: 'flutter build linux --release',
        content: 'Bash',
        time: '',
      );
      expect(withCommand.stepLabel, 'flutter build linux --release');
    });

    test('without one it falls back to plain words', () {
      final noCommand = WorkLogEntry(
        id: 'x',
        type: 'tool',
        tag: 'tool',
        filePath: '',
        command: '',
        content: 'Bash',
        time: '',
      );
      expect(noCommand.stepLabel, 'Ran a command');
    });

    test('the live step is built with its command, like the work-log copy', () {
      // Both copies of the same event are built in one place; the live one was
      // missing this single field, which is why the line read "Ran a command".
      final source = _mainSource();
      final start = source.indexOf('liveStep: isToolStep');
      expect(start, greaterThan(0));
      final block = source.substring(start, start + 1200);
      expect(
        block.contains("command: event['command']?.toString() ?? ''"),
        isTrue,
        reason: 'the live step dropped the command again',
      );
    });
  });
}

/// The real source, because the two copies of the work event are built in one
/// place and the fault was a single field missing from one of them.
String _mainSource() => File('lib/main.dart').readAsStringSync();
