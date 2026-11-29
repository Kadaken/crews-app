// BUILD 50 final resolution: narrow container-unit tests for the generic
// CrewWorkspace/CrewRail/CrewRolePanel shell only -- fixed rail width,
// Coordinator's truthful empty state, containment under long text, and
// the production selection seam. CrewWorkspace's architectBuilderPanes
// slot is exercised here with a trivial marker widget, never a fake role
// pane standing in for real Relay controls: that acceptance proof is
// crew_workspace_mounted_production_test.dart, which drives the real,
// mounted WorkbenchShell/RelaySideBySideChatColumns/_RelayStackedChatColumn
// production widgets directly.
import 'package:crews_app/crew_workspace.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness(Widget child) {
  return MaterialApp(home: Scaffold(body: child));
}

CrewsSession _session({
  required String id,
  String relayRole = '',
  String relayPartnerSessionId = '',
  String projectRoot = '/repo',
}) {
  return CrewsSession.fromJson({
    'id': id,
    'title': id,
    'agent': 'claude',
    'cwd': projectRoot,
    'project_root': projectRoot,
    'relay_role': relayRole,
    'relay_partner_session_id': relayPartnerSessionId,
  });
}

void main() {
  testWidgets(
    'a crew-mode shell renders exactly one keyed Crew rail, one keyed '
    'Coordinator panel, and mounts the supplied architectBuilderPanes',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          CrewWorkspace(
            projectLabel: 'Example Project',
            statusText: '2 chats connected',
            architectBuilderPanes: const Text('architect-builder-marker'),
            filesPane: const SizedBox.shrink(),
            workDonePane: const SizedBox.shrink(),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);
      expect(find.byKey(const ValueKey('crew-rail')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('crew-role-coordinator')),
        findsOneWidget,
      );
      expect(find.text('architect-builder-marker'), findsOneWidget);
    },
  );

  testWidgets(
    'Coordinator shows its truthful empty state -- its own label/icon '
    'exactly once, no invented status or control',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          CrewWorkspace(
            projectLabel: 'Example Project',
            statusText: '2 chats connected',
            architectBuilderPanes: const SizedBox.shrink(),
            filesPane: const SizedBox.shrink(),
            workDonePane: const SizedBox.shrink(),
          ),
        ),
      );

      final coordinator = find.byKey(const ValueKey('crew-role-coordinator'));
      expect(
        find.descendant(of: coordinator, matching: find.text('Coordinator')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: coordinator,
          matching: find.byIcon(Icons.hub_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text('No coordinator activity yet.'), findsOneWidget);
    },
  );

  testWidgets(
    'the Crew rail stays exactly 232px wide under a deliberately long status '
    'string at the app minimum size, with no overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final longStatus =
          'This is a deliberately long status string meant to test wrapping '
          'and ellipsizing behaviour inside a fixed-width rail that must '
          'never grow no matter how much text is forced into it, over and '
          'over and over again until it would otherwise overflow badly.';

      await tester.pumpWidget(
        _harness(
          CrewWorkspace(
            projectLabel: longStatus,
            statusText: longStatus,
            architectBuilderPanes: const SizedBox.shrink(),
            filesPane: const SizedBox.shrink(),
            workDonePane: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final railSize = tester.getSize(find.byKey(const ValueKey('crew-rail')));
      expect(railSize.width, 232);
    },
  );

  testWidgets(
    'the production selection seam with crew mode off returns the exact '
    'supplied normal workspace child, with no Crew rail or role-panel keys',
    (tester) async {
      const normalWorkspace = Text('normal-project-workspace-marker');

      final selected = selectProjectWorkspace(
        relayPair: null,
        buildCrewWorkspace: (_) => CrewWorkspace(
          projectLabel: 'x',
          statusText: 'x',
          architectBuilderPanes: const SizedBox.shrink(),
          filesPane: const SizedBox.shrink(),
          workDonePane: const SizedBox.shrink(),
        ),
        normalWorkspace: normalWorkspace,
      );

      expect(identical(selected, normalWorkspace), isTrue);

      await tester.pumpWidget(_harness(selected));

      expect(find.text('normal-project-workspace-marker'), findsOneWidget);
      expect(find.byKey(const ValueKey('crew-rail')), findsNothing);
      expect(find.byKey(const ValueKey('crew-role-coordinator')), findsNothing);
    },
  );

  testWidgets(
    'a valid Architect/Builder Relay pair takes the crew-shell branch; a '
    'missing, incomplete, or ordinary project session takes the unchanged '
    'normal project workspace branch',
    (tester) async {
      const normalWorkspace = Text('normal-project-workspace-marker');
      var crewBuilderCalls = 0;

      Widget selectFor((CrewsSession, CrewsSession)? pair) {
        return selectProjectWorkspace(
          relayPair: pair,
          buildCrewWorkspace: (resolved) {
            crewBuilderCalls++;
            return CrewWorkspace(
              projectLabel: resolved.$1.projectRootOrCwd,
              statusText: '2 chats connected',
              architectBuilderPanes: const SizedBox.shrink(),
              filesPane: const SizedBox.shrink(),
              workDonePane: const SizedBox.shrink(),
            );
          },
          normalWorkspace: normalWorkspace,
        );
      }

      // Real production resolution, the exact function relayPairForProjectRoot
      // production code uses -- not a hand-rolled substitute.
      final architect = _session(
        id: 'architect-1',
        relayRole: 'architect',
        relayPartnerSessionId: 'builder-1',
      );
      final builder = _session(
        id: 'builder-1',
        relayRole: 'builder',
        relayPartnerSessionId: 'architect-1',
      );
      final validPair = relayPairForProjectRoot([architect, builder], '/repo');
      expect(validPair, isNotNull);

      await tester.pumpWidget(_harness(selectFor(validPair)));
      expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);
      expect(crewBuilderCalls, 1);

      // Ordinary session, no relay role at all.
      final ordinary = _session(id: 'solo-1');
      final noPairForOrdinary = relayPairForProjectRoot([ordinary], '/repo');
      expect(noPairForOrdinary, isNull);
      await tester.pumpWidget(_harness(selectFor(noPairForOrdinary)));
      expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);
      expect(find.text('normal-project-workspace-marker'), findsOneWidget);

      // Incomplete pair: only one side has a relay role.
      final lonelyArchitect = _session(
        id: 'architect-2',
        relayRole: 'architect',
        relayPartnerSessionId: 'builder-2',
      );
      final noPairForIncomplete = relayPairForProjectRoot([
        lonelyArchitect,
      ], '/repo');
      expect(noPairForIncomplete, isNull);
      await tester.pumpWidget(_harness(selectFor(noPairForIncomplete)));
      expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);

      // Missing pair entirely (no active project relay pair resolved).
      await tester.pumpWidget(_harness(selectFor(null)));
      expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);

      expect(
        crewBuilderCalls,
        1,
        reason:
            'the crew builder must only run for the one genuinely valid pair',
      );
    },
  );
}
