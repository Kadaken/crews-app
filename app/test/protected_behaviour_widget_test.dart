// Round 6's gate printed PASS for "per-pane model and effort state" and for
// "window layout, pane split state, and collapsible sidebar" on the strength
// of tests that never drove those real widgets: resize_handle_test.dart only
// covers the divider's grab target, and nothing exercised two independent
// SessionModelControls at once. This file replaces those false claims with
// behavioral proof against the actual production widgets, reached through
// test-only public names and keys that change no behavior of their own.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _codexOption = AgentOption(
  key: 'codex',
  label: 'Codex',
  agent: 'codex',
  models: ['gpt-5.5', 'gpt-5.6-sol'],
  efforts: ['low', 'high'],
  defaultModel: 'gpt-5.5',
  defaultEffort: 'low',
  connected: true,
  local: false,
);

CrewsSession _session(
  String id, {
  String model = 'gpt-5.5',
  String effort = 'low',
}) {
  return CrewsSession.fromJson({
    'id': id,
    'title': id,
    'agent': 'codex',
    'backend': {'model': model, 'effort': effort},
  });
}

void main() {
  testWidgets(
    'two independent SessionModelControls never share a session, and a '
    'selection survives removing and recreating the control',
    (tester) async {
      var architectSession = _session('architect-session');
      var builderSession = _session('builder-session');
      final calledSessionIds = <String>[];
      var showArchitect = true;

      Future<void> handleUpdate(
        CrewsSession session, {
        String? title,
        String? model,
        String? effort,
      }) async {
        calledSessionIds.add(session.id);
        final updated = _session(
          session.id,
          model: model ?? session.model,
          effort: effort ?? session.effort,
        );
        if (session.id == architectSession.id) {
          architectSession = updated;
        } else {
          builderSession = updated;
        }
      }

      late StateSetter setState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setStateCallback) {
                setState = setStateCallback;
                return Column(
                  children: [
                    if (showArchitect)
                      KeyedSubtree(
                        key: const ValueKey('architect-controls'),
                        child: SessionModelControls(
                          session: architectSession,
                          agentOptions: const [_codexOption],
                          onUpdateSession: handleUpdate,
                        ),
                      ),
                    KeyedSubtree(
                      key: const ValueKey('builder-controls'),
                      child: SessionModelControls(
                        session: builderSession,
                        agentOptions: const [_codexOption],
                        onUpdateSession: handleUpdate,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      Finder modelDropdownIn(String key) => find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(DropdownButton<String>),
          )
          .first;

      Finder effortDropdownIn(String key) => find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(DropdownButton<String>),
          )
          .at(1);

      // Both start on the fixture's default model/effort.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('architect-controls')),
          matching: find.text('gpt-5.5'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('builder-controls')),
          matching: find.text('gpt-5.5'),
        ),
        findsOneWidget,
      );

      // Change the Architect's model. Only the Architect's callback fires,
      // and only the Architect's rendered value changes.
      await tester.tap(modelDropdownIn('architect-controls'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-5.6-sol').last);
      await tester.pumpAndSettle();
      setState(() {});
      await tester.pump();

      expect(calledSessionIds, ['architect-session']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('architect-controls')),
          matching: find.text('gpt-5.6-sol'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('builder-controls')),
          matching: find.text('gpt-5.5'),
        ),
        findsOneWidget,
        reason: 'the Builder must be untouched by the Architect\'s change',
      );

      // Remove and recreate the Architect's control entirely.
      setState(() => showArchitect = false);
      await tester.pump();
      expect(find.byKey(const ValueKey('architect-controls')), findsNothing);
      setState(() => showArchitect = true);
      await tester.pump();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('architect-controls')),
          matching: find.text('gpt-5.6-sol'),
        ),
        findsOneWidget,
        reason: 'the selection must survive the control being recreated',
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('builder-controls')),
          matching: find.text('gpt-5.5'),
        ),
        findsOneWidget,
      );

      // Now change the Builder's effort. Only the Builder's callback fires
      // this time, and the Architect (model AND effort) stays exactly as it
      // was after the previous step.
      await tester.tap(effortDropdownIn('builder-controls'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('high').last);
      await tester.pumpAndSettle();
      setState(() {});
      await tester.pump();

      expect(calledSessionIds, ['architect-session', 'builder-session']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('builder-controls')),
          matching: find.text('high'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('architect-controls')),
          matching: find.text('gpt-5.6-sol'),
        ),
        findsOneWidget,
        reason: 'the Architect model must be unaffected by the Builder change',
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('architect-controls')),
          matching: find.text('low'),
        ),
        findsOneWidget,
        reason: 'the Architect effort must be unaffected by the Builder change',
      );
    },
  );

  testWidgets(
    'dragging the real Relay divider visibly widens one pane and narrows '
    'the other, and a stored fraction reproduces the same widths',
    (tester) async {
      final architectSession = _session('architect-session');
      final builderSession = _session('builder-session');
      var fraction = 0.5;
      var dragEndCount = 0;

      Widget buildColumns() {
        return MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return SizedBox(
                  width: 1200,
                  height: 600,
                  child: RelaySideBySideChatColumns(
                    architectSession: architectSession,
                    builderSession: builderSession,
                    architectChat: const SizedBox(),
                    architectPermissionPrompts: const SizedBox(),
                    architectComposer: const SizedBox(),
                    builderChat: const SizedBox(),
                    builderPermissionPrompts: const SizedBox(),
                    builderComposer: const SizedBox(),
                    swapped: false,
                    onSwap: () {},
                    onSwitchToStacked: () {},
                    favoriteAgents: const [],
                    textScale: 1.0,
                    onAdjustZoom: (_) {},
                    splitFraction: fraction,
                    onSplitDragUpdate: (value) =>
                        setState(() => fraction = value.clamp(0.32, 0.68)),
                    onSplitDragEnd: () => dragEndCount++,
                    onToggleArchitectFold: () {},
                    onToggleBuilderFold: () {},
                  ),
                );
              },
            ),
          ),
        );
      }

      await tester.pumpWidget(buildColumns());

      final architectPaneKey = ValueKey('relay-pane-${architectSession.id}');
      final builderPaneKey = ValueKey('relay-pane-${builderSession.id}');
      final dividerKey = const ValueKey('relay-split-divider');

      final architectBefore = tester.getSize(find.byKey(architectPaneKey));
      final builderBefore = tester.getSize(find.byKey(builderPaneKey));

      await tester.drag(find.byKey(dividerKey), const Offset(150, 0));
      await tester.pump();

      final architectAfter = tester.getSize(find.byKey(architectPaneKey));
      final builderAfter = tester.getSize(find.byKey(builderPaneKey));

      expect(architectAfter.width, greaterThan(architectBefore.width));
      expect(builderAfter.width, lessThan(builderBefore.width));
      expect(dragEndCount, 1);

      final storedFraction = fraction;

      // A fresh instance built from the stored fraction (simulating a
      // reload) must reproduce the exact same measured widths -- not just
      // parse and clamp the number, actually render it.
      await tester.pumpWidget(buildColumns());
      final architectRestored = tester.getSize(find.byKey(architectPaneKey));
      expect(fraction, storedFraction);
      expect(architectRestored.width, architectAfter.width);
    },
  );

  testWidgets(
    'the sidebar actually disappears and returns from its real toggle',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('sidebar-toggle-boot-'),
      );
      addTearDown(() => dir!.delete(recursive: true));
      final store = UiBootState(path: '${dir!.path}/ui-boot-state.json');

      await tester.pumpWidget(
        MaterialApp(home: WorkbenchShell(bootState: store)),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('workbench-sidebar')), findsOneWidget);

      await tester.tap(find.byTooltip('Collapse sidebar'));
      await tester.pump();

      expect(find.byKey(const ValueKey('workbench-sidebar')), findsNothing);
      expect(find.byTooltip('Show sidebar'), findsOneWidget);

      await tester.tap(find.byTooltip('Show sidebar'));
      await tester.pump();

      expect(find.byKey(const ValueKey('workbench-sidebar')), findsOneWidget);
    },
  );

  group('A6: a collapsed sidebar survives a fresh process', () {
    // Two SEPARATE testWidgets, not one test remounting the same tree --
    // each testWidgets body gets its own independent test binding and
    // widget tree, which is what a fresh process actually is. Each also
    // owns its own temporary directory/store: neither depends on the
    // other's execution, order, or residue. (An earlier version of this
    // test tore down and remounted WorkbenchShell within a single
    // testWidgets body; that hung indefinitely even under full network
    // isolation -- unrelated to the real backend -- and is not used here.)

    testWidgets(
      'writer: the real toggle persists the collapse to its own disk store',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Real dart:io async before the first pump must run through
        // runAsync -- awaited directly, it hangs the test binding
        // indefinitely (confirmed: reproduces with plain WorkbenchShell()
        // and no custom UiBootState at all, so it is a test-harness fact,
        // not anything about the boot-state wiring).
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('a6-writer'),
        );
        addTearDown(() => dir!.delete(recursive: true));
        final store = UiBootState(path: '${dir!.path}/ui-boot-state.json');

        await tester.pumpWidget(
          MaterialApp(home: WorkbenchShell(bootState: store)),
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('workbench-sidebar')), findsOneWidget);
        await tester.tap(find.byTooltip('Collapse sidebar'));
        await tester.pump();
        expect(find.byKey(const ValueKey('workbench-sidebar')), findsNothing);
        expect(store.read().sidebarCollapsed, isTrue);
      },
    );

    testWidgets(
      'reader: a fresh State reads a pre-seeded collapse from its own disk store and can still show it',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('a6-reader'),
        );
        addTearDown(() => dir!.delete(recursive: true));
        final store = UiBootState(path: '${dir!.path}/ui-boot-state.json');
        store.write(scope: '', projectRoot: '', sidebarCollapsed: true);

        await tester.pumpWidget(
          MaterialApp(home: WorkbenchShell(bootState: store)),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('workbench-sidebar')),
          findsNothing,
          reason: 'the collapsed state must survive a fresh process',
        );
        expect(find.byTooltip('Show sidebar'), findsOneWidget);

        await tester.tap(find.byTooltip('Show sidebar'));
        await tester.pump();

        expect(find.byKey(const ValueKey('workbench-sidebar')), findsOneWidget);
        expect(store.read().sidebarCollapsed, isFalse);
      },
    );
  });
}
