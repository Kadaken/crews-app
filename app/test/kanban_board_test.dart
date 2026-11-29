// Drives the Kanban board through the Flutter engine: phase inference, column
// rendering, tap-to-select, and an actual drag-to-move between columns.
import 'package:crews_app/kanban_board.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _s({
  required String id,
  String title = 'card',
  String phase = '',
  String branch = '',
  int turns = 0,
}) => CrewsSession.fromJson({
  'id': id,
  'title': title,
  'agent': 'claude',
  'kanban_phase': phase,
  'worktree_branch': branch,
  'turn_count': turns,
  'updated_at': '2026-07-04T12:00:00Z',
});

void main() {
  test('effectiveKanbanPhase: explicit wins, else inferred from state', () {
    expect(_s(id: 'a', phase: 'done').effectiveKanbanPhase, 'done');
    expect(_s(id: 'a', branch: 'crews/worker-x').effectiveKanbanPhase, 'review');
    expect(_s(id: 'a', turns: 3).effectiveKanbanPhase, 'implementing');
    expect(_s(id: 'a').effectiveKanbanPhase, 'backlog');
    // An explicit phase overrides any inference.
    expect(
      _s(
        id: 'a',
        phase: 'planning',
        branch: 'crews/worker-x',
        turns: 5,
      ).effectiveKanbanPhase,
      'planning',
    );
    // A bogus explicit phase falls back to inference (never trusts junk).
    expect(
      _s(id: 'a', phase: 'nonsense', turns: 2).effectiveKanbanPhase,
      'implementing',
    );
  });

  testWidgets('board renders 5 columns and tap-to-select closes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sessions = [
      _s(id: 's1', title: 'Backlog card'),
      _s(id: 's2', title: 'Review card', branch: 'crews/worker-abc'),
      _s(id: 's3', title: 'Done card', phase: 'done'),
    ];
    String? selected;
    await _openBoard(tester, sessions, onSelect: (id) => selected = id);

    for (final c in ['Backlog', 'Planning', 'Implementing', 'Review', 'Done']) {
      expect(find.text(c), findsOneWidget, reason: 'column $c');
    }
    expect(find.text('Backlog card'), findsOneWidget);
    expect(find.text('Review card'), findsOneWidget);
    expect(find.text('Done card'), findsOneWidget);

    await tester.tap(find.text('Done card'));
    await tester.pumpAndSettle();
    expect(selected, 's3');
    expect(find.text('Backlog'), findsNothing); // board closed
  });

  testWidgets('dragging a card to another column persists the new phase', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sessions = [_s(id: 's1', title: 'Movable card')];
    String? movedId;
    String? movedPhase;
    await _openBoard(
      tester,
      sessions,
      onSetPhase: (id, phase) async {
        movedId = id;
        movedPhase = phase;
      },
    );

    // The card starts in Backlog; drag it onto the Done column header's area.
    final cardCenter = tester.getCenter(find.text('Movable card'));
    final doneCenter = tester.getCenter(find.text('Done'));
    await tester.drag(find.text('Movable card'), doneCenter - cardCenter);
    await tester.pumpAndSettle();

    expect(movedId, 's1');
    expect(movedPhase, 'done');
  });
}

Future<void> _openBoard(
  WidgetTester tester,
  List<CrewsSession> sessions, {
  void Function(String id)? onSelect,
  Future<void> Function(String id, String phase)? onSetPhase,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showKanbanBoard(
              context,
              sessions: sessions,
              activeSessionId: sessions.isEmpty ? null : sessions.first.id,
              onSelectSession: onSelect ?? (_) {},
              onSetPhase: onSetPhase ?? (_, _) async {},
            ),
            child: const Text('OPEN'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('OPEN'));
  await tester.pumpAndSettle();
}
