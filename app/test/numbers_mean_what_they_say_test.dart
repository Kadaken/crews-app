// The numbers in the usage strip and the Tools dialog mean what their labels
// say.
//
// Found by reading one window: the strip said "Tools 99", the breakdown beside
// it listed 54, the session line showed the running turn's tool tokens under a
// "Whole session" label, and the session cost read $2,878 against $585 actually
// spent.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsMessage assistant({int tools = 0, int toolTokens = 0, double? cost}) {
  return CrewsMessage(
    id: 'm',
    role: 'assistant',
    content: 'x',
    agent: 'claude',
    outputTokens: 1,
    toolCallCount: tools,
    toolTokens: toolTokens,
    reportedCostUsd: cost,
  );
}

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('only a tool call counts under a label that says Tools', () {
    // It used to add 1 for every work event -- reasoning, reports, notes --
    // so the strip and the breakdown disagreed about the same turn.
    final counter = main.indexOf('liveToolCalls += 1;');
    expect(counter, greaterThan(0));
    final guard = main.lastIndexOf('if (isToolCall) {', counter);
    expect(guard, greaterThan(0));
    // Nothing closes the guard between it and the increment.
    expect(main.substring(guard, counter).contains('\n            }'), isFalse);
  });

  test('the live count uses the same three kinds the server counts', () {
    expect(
      main.contains(
        "final isToolCall = isToolStep || workKind == 'fileChange';",
      ),
      isTrue,
    );
  });

  test('the session total adds up its turns tool tokens', () {
    final total = sessionUsageTotalFromMessages([
      assistant(tools: 2, toolTokens: 1000),
      assistant(tools: 3, toolTokens: 2500),
    ]);
    expect(total.toolCalls, 5);
    expect(total.toolTokens, 3500);
  });

  test('a session with no tool tokens recorded reports none, not one turn', () {
    final total = sessionUsageTotalFromMessages([assistant(tools: 1)]);
    expect(total.toolTokens, 0);
  });

  test('per-turn costs still add up across the session', () {
    final total = sessionUsageTotalFromMessages([
      assistant(cost: 1.5),
      assistant(cost: 2.25),
    ]);
    expect(total.reportedCostUsd, closeTo(3.75, 1e-9));
  });
}
