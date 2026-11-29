// BUILD 35 (Section N) — the queued-prompts reorder arrows' tooltips.
//
// Drives the real production QueueReorderArrow widget (the one actually
// used by _QueueDialogState._card()'s Up/Down controls) via Tooltip's own
// lookup mechanism -- never a source-shape/string assertion against
// main.dart.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const upTooltip = 'Move queued message up';
const downTooltip = 'Move queued message down';

Widget _harness(List<Widget> children) {
  return MaterialApp(
    home: Scaffold(body: Column(children: children)),
  );
}

void main() {
  testWidgets('the Up arrow (enabled) exposes its exact tooltip', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness([
        QueueReorderArrow(
          icon: Icons.keyboard_arrow_up,
          tooltip: upTooltip,
          onTap: () {},
        ),
      ]),
    );

    expect(find.byTooltip(upTooltip), findsOneWidget);
    expect(find.byTooltip(downTooltip), findsNothing);
  });

  testWidgets('the Down arrow (enabled) exposes its exact, distinct tooltip', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness([
        QueueReorderArrow(
          icon: Icons.keyboard_arrow_down,
          tooltip: downTooltip,
          onTap: () {},
        ),
      ]),
    );

    expect(find.byTooltip(downTooltip), findsOneWidget);
    expect(find.byTooltip(upTooltip), findsNothing);
  });

  testWidgets(
    'a disabled Up arrow (onTap null, the first-item boundary) keeps its name',
    (tester) async {
      await tester.pumpWidget(
        _harness([
          const QueueReorderArrow(
            icon: Icons.keyboard_arrow_up,
            tooltip: upTooltip,
            onTap: null,
          ),
        ]),
      );

      expect(find.byTooltip(upTooltip), findsOneWidget);
      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNull);
    },
  );

  testWidgets(
    'a disabled Down arrow (onTap null, the last-item boundary) keeps its name',
    (tester) async {
      await tester.pumpWidget(
        _harness([
          const QueueReorderArrow(
            icon: Icons.keyboard_arrow_down,
            tooltip: downTooltip,
            onTap: null,
          ),
        ]),
      );

      expect(find.byTooltip(downTooltip), findsOneWidget);
      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNull);
    },
  );

  testWidgets(
    'both arrows side by side (as in the real dialog column) each keep their own distinct tooltip',
    (tester) async {
      await tester.pumpWidget(
        _harness([
          Column(
            children: const [
              QueueReorderArrow(
                icon: Icons.keyboard_arrow_up,
                tooltip: upTooltip,
                onTap: null,
              ),
              QueueReorderArrow(
                icon: Icons.keyboard_arrow_down,
                tooltip: downTooltip,
                onTap: null,
              ),
            ],
          ),
        ]),
      );

      expect(find.byTooltip(upTooltip), findsOneWidget);
      expect(find.byTooltip(downTooltip), findsOneWidget);

      // Up never receives Down's text and vice versa: each IconButton's
      // own tooltip must match only its own icon.
      final upButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.keyboard_arrow_up),
          matching: find.byType(IconButton),
        ),
      );
      final downButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.keyboard_arrow_down),
          matching: find.byType(IconButton),
        ),
      );
      expect(upButton.tooltip, upTooltip);
      expect(downButton.tooltip, downTooltip);
      expect(upButton.tooltip, isNot(downButton.tooltip));
    },
  );
}
