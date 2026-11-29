import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:crews_app/command_palette.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:super_clipboard/super_clipboard.dart' show Formats;

void main() {
  _chooserTests();
  _queueButtonTests();
  _usageLimitWindowLabelTests();
  testWidgets('renders the native workbench shell', (tester) async {
    // Crews is a desktop app; pump it at a realistic desktop window size rather
    // than Flutter's 800x600 default (the shell legitimately needs desktop
    // dimensions — at 600px tall it overflows by a few px, which is not a real
    // condition the windowed app ever hits).
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const CrewsApp());
    await tester.pump();

    expect(find.text('Crews'), findsOneWidget);
    // The brand subtitle is a single "Native <version>" string, e.g.
    // "Native v4.8.0-beta". Matched by that PREFIX rather than by the bare word
    // "Native": the loose match caught any other text containing it too, so the
    // test passed or failed depending on whether the machine running it happened
    // to have a project whose path contains the word. It did, and the test began
    // failing for a reason that had nothing to do with the app.
    expect(find.textContaining(RegExp(r'^Native v')), findsOneWidget);
  });

  testWidgets('ctrl wheel zoom changes text size without scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var scale = 1.0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ScopedTextZoom(
              scale: scale,
              onAdjust: (delta) => setState(() => scale += delta / 100),
              child: ListView.builder(
                controller: controller,
                itemCount: 100,
                itemBuilder: (_, index) =>
                    SizedBox(height: 40, child: Text('Message $index')),
              ),
            ),
          ),
        ),
      ),
    );
    controller.jumpTo(600);
    await tester.pump();
    final before = controller.offset;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(ScopedTextZoom)),
        scrollDelta: const Offset(0, -120),
      ),
    );
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(scale, closeTo(1.02, 0.001));
    expect(controller.offset, before);
  });

  testWidgets('actual project list scrolls and keeps open separate from chat', (
    tester,
  ) async {
    final projects = List.generate(
      24,
      (index) => CrewsProject(
        id: 'p$index',
        name: 'Project $index',
        root: '/tmp/project-$index',
        managed: false,
        chatCount: index,
        latestSessionId: index == 0 ? '' : 's$index',
        latestSessionTitle: index == 0 ? '' : 'Chat $index',
        updatedAtIso: '',
      ),
    );
    String? selectedRoot;
    String? chatRoot;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 304,
            height: 340,
            child: CrewsProjectList(
              projects: projects,
              selectedRoot: '',
              loading: false,
              onSelect: (root) => selectedRoot = root,
              onNewChat: (root) => chatRoot = root,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('project-list')), findsOneWidget);
    expect(find.text('Project 0'), findsOneWidget);
    expect(find.text('Project 23'), findsNothing);

    final projectList = find.byKey(const ValueKey('project-list'));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(projectList),
        scrollDelta: const Offset(0, 1400),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Project 23'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('project-row-p23')));
    await tester.pump();
    expect(selectedRoot, '/tmp/project-23');
    expect(chatRoot, isNull);

    await tester.tap(find.byKey(const ValueKey('project-new-chat-p23')));
    await tester.pump();
    expect(chatRoot, '/tmp/project-23');
  });

  testWidgets('project row lights the busy dot only for its own root', (
    tester,
  ) async {
    final projects = [
      const CrewsProject(
        id: 'p0',
        name: 'Busy Project',
        root: '/tmp/project-0',
        managed: false,
        chatCount: 1,
        latestSessionId: '',
        latestSessionTitle: '',
        updatedAtIso: '',
      ),
      const CrewsProject(
        id: 'p1',
        name: 'Quiet Project',
        root: '/tmp/project-1',
        managed: false,
        chatCount: 1,
        latestSessionId: '',
        latestSessionTitle: '',
        updatedAtIso: '',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 304,
            height: 340,
            child: CrewsProjectList(
              projects: projects,
              selectedRoot: '',
              loading: false,
              busyRoots: const {'/tmp/project-0'},
              onSelect: (_) {},
              onNewChat: (_) {},
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('project-busy-p0')), findsOneWidget);
    expect(find.byKey(const ValueKey('project-busy-p1')), findsNothing);
  });

  test('parses bridge app-state agent options', () {
    final state = CrewsAppState.fromJson({
      'cwd': '/tmp/project',
      'agent_options': [
        {
          'key': 'codex',
          'label': 'Codex',
          'agent': 'codex',
          'models': ['gpt-5.5'],
          'efforts': ['high'],
          'default_model': 'gpt-5.5',
          'default_effort': 'high',
        },
      ],
      'handoff_preferences': {
        'mode': 'sequence',
        'sequence': ['claude', 'codex'],
      },
      'claude_orchestration': {
        'mode': 'smart',
        'response_style': {'preset': 'plain'},
      },
      'display_preferences': {'app_scale': 1.1},
      'active_workspace_index': 1,
      'workspace_tabs': [
        {
          'title': 'Old',
          'agent': 'claude',
          'cwd': '/tmp/project',
          'model': 'opus',
          'effort': 'high',
          'session_id': 'old-session',
        },
        {
          'title': 'Current',
          'agent': 'codex',
          'cwd': '/tmp/project',
          'model': 'gpt-5.5',
          'effort': 'xhigh',
          'session_id': 'current-session',
        },
      ],
      'custom_clients': [
        {
          'key': 'custom-aider',
          'label': 'Aider',
          'command': 'aider --message {prompt}',
          'model': 'sonnet',
          'persistent': false,
        },
      ],
      'memory_preferences': {'auto_update': 'smart'},
      'onboarding_version': 1,
    });

    expect(state.cwd, '/tmp/project');
    expect(state.agentOptions.single.key, 'codex');
    expect(state.agentOptions.single.defaultModel, 'gpt-5.5');
    expect(state.handoffPreferences['mode'], 'sequence');
    expect(state.claudeOrchestration['mode'], 'smart');
    expect(state.customClients.single.key, 'custom-aider');
    expect(state.displayPreferences['app_scale'], 1.1);
    expect(state.memoryPreferences['auto_update'], 'smart');
    expect(state.onboardingVersion, 1);
    expect(state.activeWorkspaceIndex, 1);
    expect(state.workspaceTabs.map((tab) => tab.sessionId), [
      'old-session',
      'current-session',
    ]);
    // No codex_sandbox in the payload → defaults to the safe workspace-write.
    expect(state.codexSandbox, 'workspace-write');
  });

  test('app-state carries an explicit codex sandbox mode', () {
    final state = CrewsAppState.fromJson({
      'cwd': '/tmp/p',
      'codex_sandbox': 'read-only',
    });
    expect(state.codexSandbox, 'read-only');
    expect(CrewsAppState.fallback().codexSandbox, 'workspace-write');
    expect(CrewsAppState.fallback().onboardingVersion, 0);
  });

  test('keeps raw session agent for native control choices', () {
    final session = CrewsSession.fromJson({
      'id': 'session-1',
      'title': 'Wayfinder',
      'agent': 'ollama',
      'backend': {'model': 'qwen3:8b'},
      'cwd': '~',
      'project_root': '~/project',
      'origin': 'local',
      'created_at': '2026-07-01T12:00:00-04:00',
      'turn_count': 0,
      'worker_job_id': 'worker-job',
    });

    expect(session.rawAgent, 'ollama');
    expect(session.agent, 'local');
    expect(session.model, 'qwen3:8b');
    expect(session.projectRootOrCwd, '~/project');
    expect(session.isWorker, isTrue);
  });

  test('new sessions fall back when current session cwd is stale', () {
    final validAppCwd = Directory.systemTemp.createTempSync('crews-app-cwd-');
    final validProjectRoot = Directory.systemTemp.createTempSync('crews-root-');
    addTearDown(() {
      validAppCwd.deleteSync(recursive: true);
      validProjectRoot.deleteSync(recursive: true);
    });

    final staleCwd = '${validAppCwd.path}-deleted';
    final session = CrewsSession.fromJson({
      'id': 'session-1',
      'title': 'Old terminal session',
      'agent': 'codex',
      'backend': {'model': 'gpt-5.5', 'effort': 'xhigh'},
      'cwd': staleCwd,
      'project_root': validProjectRoot.path,
      'origin': 'codex-terminal',
      'created_at': '2026-07-01T12:00:00-04:00',
    });

    expect(
      existingCwdForNewSession(session, validAppCwd.path),
      validProjectRoot.path,
    );

    final noProjectRoot = CrewsSession.fromJson({
      'id': 'session-2',
      'title': 'Old terminal session',
      'agent': 'codex',
      'backend': {'model': 'gpt-5.5', 'effort': 'xhigh'},
      'cwd': staleCwd,
      'project_root': '',
      'origin': 'codex-terminal',
      'created_at': '2026-07-01T12:00:00-04:00',
    });

    expect(
      existingCwdForNewSession(noProjectRoot, validAppCwd.path),
      validAppCwd.path,
    );
  });

  test('free chats use an isolated app workspace, never the whole home', () {
    final appCwd = Directory.systemTemp.createTempSync('crews-project-cwd-');
    final home = Directory.systemTemp.createTempSync('crews-free-chat-home-');
    addTearDown(() {
      appCwd.deleteSync(recursive: true);
      home.deleteSync(recursive: true);
    });

    expect(
      freeChatCwdForNewSession(appCwd.path, home: home.path),
      '${home.path}/.config/crews/workspace',
    );
    expect(freeChatCwdForNewSession(appCwd.path), isEmpty);
  });

  test(
    'a given config root wins: the workspace is its child, nothing lands under the fake installed home',
    () {
      final appCwd = Directory.systemTemp.createTempSync('crews-project-cwd-');
      final home = Directory.systemTemp.createTempSync('crews-installed-home-');
      final configRoot = Directory.systemTemp.createTempSync(
        'crews-override-root-',
      );
      addTearDown(() {
        appCwd.deleteSync(recursive: true);
        home.deleteSync(recursive: true);
        configRoot.deleteSync(recursive: true);
      });

      final cwd = freeChatCwdForNewSession(
        appCwd.path,
        home: home.path,
        configRoot: configRoot.path,
      );

      expect(cwd, '${configRoot.path}/workspace');
      expect(Directory(cwd).existsSync(), isTrue);
      expect(
        Directory('${home.path}/.config').existsSync(),
        isFalse,
        reason: 'the fake installed home must stay untouched',
      );
    },
  );

  test('parses session artifacts', () {
    final artifact = ArtifactEntry.fromJson({
      'name': 'report.md',
      'path': '/tmp/report.md',
      'size': 1536,
      'modified': 123,
      'is_text': true,
    });

    expect(artifact.name, 'report.md');
    expect(artifact.kindLabel, 'Text');
    expect(artifact.sizeLabel, '2 KB');
  });

  test(
    'terminal message layout separates headings, bullets, code, and prose',
    () {
      final blocks = terminalTextBlocks('''
**Result**
- **Fixed** the meter
- Kept `terminal green`

Plain explanation.
''');

      expect(blocks.map((block) => block.kind), [
        TerminalTextBlockKind.heading,
        TerminalTextBlockKind.bullet,
        TerminalTextBlockKind.bullet,
        TerminalTextBlockKind.blank,
        TerminalTextBlockKind.paragraph,
        TerminalTextBlockKind.blank,
      ]);
      expect(blocks[0].text, 'Result');
      expect(blocks[1].text, '**Fixed** the meter');
    },
  );

  test('parses terminal snapshots', () {
    final snapshot = TerminalSnapshot.fromJson({
      'output': 'CREWS_TERMINAL_OK',
      'cursor': 24,
      'alive': true,
    });

    expect(snapshot.output, 'CREWS_TERMINAL_OK');
    expect(snapshot.cursor, 24);
    expect(snapshot.alive, isTrue);
  });

  test('parses native history sync results', () {
    final result = NativeHistorySyncResult.fromJson({
      'created': 2,
      'updated': '5',
      'removed': 1,
    });

    expect(result.changed, 8);
    expect(
      result.statusLabel,
      'Recovered native sessions: 2 new, 5 refreshed, 1 removed',
    );
  });

  test('sorts sessions for the organize menu', () {
    final sessions = [
      _session('beta', 'Beta', '2026-07-01T09:00:00-04:00'),
      _session('alpha', 'alpha', '2026-07-02T09:00:00-04:00'),
      _session('gamma', 'Gamma', '2026-06-30T09:00:00-04:00'),
    ];

    expect(
      sortCrewsSessions(
        sessions,
        SessionSortMode.newest,
      ).map((session) => session.id),
      ['alpha', 'beta', 'gamma'],
    );
    expect(
      sortCrewsSessions(
        sessions,
        SessionSortMode.az,
      ).map((session) => session.id),
      ['alpha', 'beta', 'gamma'],
    );
    expect(
      sortCrewsSessions(
        sessions,
        SessionSortMode.za,
      ).map((session) => session.id),
      ['gamma', 'beta', 'alpha'],
    );
  });

  test('selects safe bulk session cleanup candidates', () {
    final now = DateTime.parse('2026-07-02T12:00:00-04:00');
    final sessions = [
      _session('active', 'Active', '2026-05-01T09:00:00-04:00'),
      _session('old', 'Old', '2026-05-15T09:00:00-04:00'),
      _session('fresh', 'Fresh', '2026-07-01T09:00:00-04:00'),
      _session(
        'worker',
        'Worker',
        '2026-05-15T09:00:00-04:00',
        workerJobId: 'worker-job',
      ),
    ];

    expect(
      bulkDeleteSessionCandidates(
        sessions,
        activeId: 'active',
        kind: SessionBulkDeleteKind.olderThan30Days,
        now: now,
      ).map((session) => session.id),
      ['old'],
    );
    expect(
      bulkDeleteSessionCandidates(
        sessions,
        activeId: 'active',
        kind: SessionBulkDeleteKind.others,
        now: now,
      ).map((session) => session.id),
      ['old', 'fresh'],
    );
    expect(
      bulkDeleteSessionCandidates(
        sessions,
        activeId: null,
        kind: SessionBulkDeleteKind.others,
        now: now,
      ),
      isEmpty,
    );
  });

  test('keeps native workspace tabs explicit and pruned', () {
    final sessions = [
      _session('one', 'One', '2026-07-01T09:00:00-04:00'),
      _session('two', 'Two', '2026-07-01T10:00:00-04:00'),
      _session('three', 'Three', '2026-07-01T11:00:00-04:00'),
    ];

    expect(
      syncOpenSessionTabIds(
        openIds: ['stale', 'one'],
        sessions: sessions,
        activeId: 'two',
      ),
      ['one', 'two'],
    );
    expect(
      openSessionTabIds(
        openIds: ['one', 'two'],
        sessions: sessions,
        sessionId: 'three',
        maxTabs: 2,
      ),
      ['two', 'three'],
    );
    expect(
      openSessionTabs(
        openIds: ['three', 'missing', 'one'],
        sessions: sessions,
        activeId: 'two',
      ).map((session) => session.id),
      ['three', 'one', 'two'],
    );
  });

  group('the top tab bar follows the sidebar tab', () {
    final loose = _session('loose', 'Loose', '2026-07-01T09:00:00-04:00');
    final other = _session('loose2', 'Loose 2', '2026-07-01T09:30:00-04:00');
    final chat = _session(
      'chat',
      'Project chat',
      '2026-07-01T10:00:00-04:00',
      projectRoot: '/p/one',
      projectChat: true,
    );
    final tabs = [loose, chat, other];

    test('Conversations shows loose chats only', () {
      expect(
        tabsForSidebarScope(
          tabs: tabs,
          scope: 'primary',
          activeId: 'loose',
        ).map((session) => session.id),
        ['loose', 'loose2'],
      );
    });

    test('Projects shows project chats only', () {
      expect(
        tabsForSidebarScope(
          tabs: tabs,
          scope: 'project',
          activeId: 'chat',
        ).map((session) => session.id),
        ['chat'],
      );
    });

    test('the lit tab is never hidden by the filter', () {
      // A scope whose own tabs are all closed must still draw the tab whose
      // pane is on screen, or the row goes empty above a full pane.
      expect(
        tabsForSidebarScope(
          tabs: tabs,
          scope: 'project',
          activeId: 'loose',
        ).map((session) => session.id),
        ['loose', 'chat'],
      );
    });

    test('hiding a tab never removes it from the durable list', () {
      // The filter is a view over openSessionTabs, which stays whole — it is
      // what gets persisted, so switching sidebar tabs cannot close anything.
      expect(tabs.length, 3);
      expect(
        tabsForSidebarScope(tabs: tabs, scope: 'primary', activeId: 'loose') +
            tabsForSidebarScope(tabs: tabs, scope: 'project', activeId: 'chat'),
        containsAll(<CrewsSession>[loose, other, chat]),
      );
    });
  });

  test('project chats are regular closable top-level tabs (v3.9.5 owner '
      'redesign — reverses the 2026-07-22 never-a-tab rule)', () {
    final loose = _session('loose', 'Loose', '2026-07-01T09:00:00-04:00');
    final projectChat = _session(
      'proj-chat',
      'Project Chat',
      '2026-07-01T10:00:00-04:00',
      projectChat: true,
      projectId: 'proj-1',
    );
    final sessions = [loose, projectChat];

    // Opening a project chat adds it as an open tab like any other chat.
    expect(
      openSessionTabIds(
        openIds: ['loose'],
        sessions: sessions,
        sessionId: 'proj-chat',
      ),
      ['loose', 'proj-chat'],
    );

    // As the active session it is kept/added by the sync pass too.
    expect(
      syncOpenSessionTabIds(
        openIds: ['loose'],
        sessions: sessions,
        activeId: 'proj-chat',
      ),
      ['loose', 'proj-chat'],
    );

    // A persisted project-chat tab id survives a restart intact.
    expect(
      syncOpenSessionTabIds(
        openIds: ['proj-chat', 'loose'],
        sessions: sessions,
        activeId: 'loose',
      ),
      ['proj-chat', 'loose'],
    );

    // Unknown/stale ids still self-heal away.
    expect(
      syncOpenSessionTabIds(
        openIds: ['ghost', 'loose'],
        sessions: sessions,
        activeId: 'loose',
      ),
      ['loose'],
    );
  });

  test('orders split panes by open tab order', () {
    final tabs = [
      _session('one', 'One', '2026-07-01T09:00:00-04:00'),
      _session('two', 'Two', '2026-07-01T10:00:00-04:00'),
      _session('three', 'Three', '2026-07-01T11:00:00-04:00'),
      _session('four', 'Four', '2026-07-01T12:00:00-04:00'),
    ];

    expect(orderedSplitPairForTabs(tabs, 'three', 'four'), ('three', 'four'));
    expect(orderedSplitPairForTabs(tabs, 'three', 'two'), ('two', 'three'));
    expect(orderedSplitPairForTabs(tabs, 'three', 'three'), isNull);
  });

  test('keeps split tabs adjacent and drags linked pair as one', () {
    expect(
      placeSplitPairAdjacent(
        openIds: ['one', 'two', 'three', 'four'],
        leftId: 'three',
        rightId: 'one',
      ),
      ['three', 'one', 'two', 'four'],
    );
    expect(
      reorderWorkspaceTabs(
        openIds: ['one', 'two', 'three', 'four'],
        sourceId: 'two',
        targetId: 'four',
        insertAfter: true,
        splitEnabled: true,
        splitLeftId: 'two',
        splitRightId: 'three',
      ),
      ['one', 'four', 'two', 'three'],
    );
    expect(
      reorderWorkspaceTabs(
        openIds: ['one', 'two', 'three', 'four'],
        sourceId: 'four',
        targetId: 'two',
        insertAfter: false,
        splitEnabled: true,
        splitLeftId: 'two',
        splitRightId: 'three',
      ),
      ['one', 'four', 'two', 'three'],
    );
    expect(
      reorderWorkspaceTabs(
        openIds: ['one', 'two', 'three', 'four'],
        sourceId: 'one',
        targetId: 'two',
        insertAfter: true,
        splitEnabled: true,
        splitLeftId: 'two',
        splitRightId: 'three',
      ),
      ['two', 'three', 'one', 'four'],
    );
    expect(
      reorderWorkspaceTabs(
        openIds: ['one', 'two', 'three', 'four'],
        sourceId: 'four',
        targetId: 'three',
        insertAfter: false,
        splitEnabled: true,
        splitLeftId: 'two',
        splitRightId: 'three',
      ),
      ['one', 'four', 'two', 'three'],
    );
    expect(
      reorderWorkspaceTabs(
        openIds: ['one', 'two', 'four', 'three'],
        sourceId: 'two',
        targetId: 'three',
        insertAfter: false,
        splitEnabled: true,
        splitLeftId: 'two',
        splitRightId: 'three',
      ),
      ['one', 'two', 'three', 'four'],
    );
  });

  test('restores saved split panes only when both tabs are open', () {
    final sessions = [
      _session('one', 'One', '2026-07-01T09:00:00-04:00'),
      _session('two', 'Two', '2026-07-01T10:00:00-04:00'),
      _session('three', 'Three', '2026-07-01T11:00:00-04:00'),
    ];
    final state = CrewsAppState.fromJson({
      'workspace_tabs': [
        {
          'title': 'One',
          'agent': 'codex',
          'cwd': '/tmp',
          'model': 'gpt-5.5',
          'effort': 'high',
          'session_id': 'one',
        },
        {
          'title': 'Two',
          'agent': 'claude',
          'cwd': '/tmp',
          'model': 'opus',
          'effort': 'high',
          'session_id': 'two',
        },
      ],
      'split_view_enabled': true,
      'split_left_session_id': 'two',
      'split_right_session_id': 'one',
    });

    expect(
      restoredSplitPairForWorkspaceState(
        appState: state,
        openIds: ['one', 'two'],
        sessions: sessions,
      ),
      ('two', 'one'),
    );
    expect(
      restoredSplitPairForWorkspaceState(
        appState: state,
        openIds: ['one'],
        sessions: sessions,
      ),
      isNull,
    );
    expect(
      validSplitPairForOpenTabs(
        enabled: true,
        leftId: 'one',
        rightId: 'one',
        openIds: ['one', 'two'],
        sessions: sessions,
      ),
      isNull,
    );
  });

  test('filters sidebar scope without dropping open-tab candidates', () {
    final primary = _session('primary', 'Primary', '2026-07-01T09:00:00-04:00');
    final terminal = _session(
      'terminal',
      'Terminal',
      '2026-07-01T10:00:00-04:00',
      origin: 'codex-terminal',
    );
    final imported = _session(
      'imported',
      'Imported',
      '2026-07-01T11:00:00-04:00',
      origin: 'claude-terminal',
      userImported: true,
    );
    final worker = _session(
      'worker',
      'Worker',
      '2026-07-01T12:00:00-04:00',
      workerJobId: 'job-1',
    );
    final all = [primary, terminal, imported, worker];

    // v4.0.3: Conversations lists loose + terminal chats only — project
    // chats live solely under their project in the Projects tab, and
    // workers never appear in any scope.
    final projectChat = _session(
      'proj-chat',
      'Project Chat',
      '2026-07-01T13:00:00-04:00',
      projectRoot: '/tmp/project',
      projectChat: true,
    );
    final withProject = [...all, projectChat];
    expect(sessionsForScope(withProject, 'primary').map((s) => s.id), [
      'primary',
      'terminal',
      'imported',
    ]);
    expect(sessionsForScope(withProject, 'project').map((s) => s.id), [
      'primary',
      'terminal',
      'imported',
    ]);
  });

  test(
    'filters related sessions but matches the active project chat exactly',
    () {
      final active = _session(
        'active',
        'Active',
        '2026-07-01T09:00:00-04:00',
        cwd: '/tmp/project',
        projectRoot: '/tmp/project',
      );
      final nested = _session(
        'nested',
        'Nested',
        '2026-07-01T10:00:00-04:00',
        cwd: '/tmp/project/packages/app',
        projectRoot: '/tmp/project',
        origin: 'codex-terminal',
      );
      final parent = _session(
        'parent',
        'Parent',
        '2026-07-01T10:30:00-04:00',
        cwd: '/tmp',
        projectRoot: '/tmp',
      );
      final other = _session(
        'other',
        'Other',
        '2026-07-01T11:00:00-04:00',
        cwd: '/tmp/other',
      );
      final worker = _session(
        'worker',
        'Worker',
        '2026-07-01T12:00:00-04:00',
        cwd: '/tmp/project',
        workerJobId: 'job-1',
      );

      expect(
        sessionsForProject([
          active,
          nested,
          other,
          worker,
        ], active).map((session) => session.id),
        ['active', 'nested'],
      );
      expect(pathsRelated('/tmp/project', '/tmp/project/packages/app'), isTrue);
      expect(pathsRelated('/tmp/project', '/tmp/other'), isFalse);

      expect(sessionBelongsToProject(active, '/tmp/project'), isTrue);
      expect(sessionBelongsToProject(nested, '/tmp/project'), isTrue);
      expect(sessionBelongsToProject(parent, '/tmp/project'), isFalse);
      expect(
        sessionBelongsToProject(active, '/tmp/project/packages/app'),
        isFalse,
      );
      expect(sessionBelongsToProject(other, '/tmp/project'), isFalse);
      expect(sessionBelongsToProject(worker, '/tmp/project'), isFalse);
    },
  );

  test(
    "lists a project's own chats newest-first and lights its busy predicate",
    () {
      final chatOld = _session(
        'chat-old',
        'Chat Old',
        '2026-07-01T09:00:00-04:00',
        cwd: '/tmp/project',
        projectChat: true,
        projectId: 'proj-1',
      );
      final chatNew = _session(
        'chat-new',
        'Chat New',
        '2026-07-01T11:00:00-04:00',
        cwd: '/tmp/project',
        projectChat: true,
        projectId: 'proj-1',
      );
      final looseInSameFolder = _session(
        'loose',
        'Loose',
        '2026-07-01T12:00:00-04:00',
        cwd: '/tmp/project',
      );
      final otherProjectChat = _session(
        'other-proj-chat',
        'Other',
        '2026-07-01T10:00:00-04:00',
        cwd: '/tmp/other',
        projectChat: true,
        projectId: 'proj-2',
      );
      final sessions = [chatOld, chatNew, looseInSameFolder, otherProjectChat];

      // Only explicit project chats for THIS root, newest first — a loose
      // session that merely shares the folder is not one of "that project's
      // chats".
      expect(
        projectChatSessionsForRoot(sessions, '/tmp/project').map((s) => s.id),
        ['chat-new', 'chat-old'],
      );
      expect(projectChatSessionsForRoot(sessions, ''), isEmpty);

      expect(activeProjectChatForRoot(chatNew, '/tmp/project')?.id, 'chat-new');
      expect(
        activeProjectChatForRoot(looseInSameFolder, '/tmp/project'),
        isNull,
      );
      expect(activeProjectChatForRoot(chatNew, '/tmp/other'), isNull);

      expect(
        busyProjectRoots(sessions: sessions, sendingSessionIds: {'chat-old'}),
        {'/tmp/project'},
      );
      // A sending LOOSE session in the same folder does not light the
      // project — only its own explicit project chats count.
      expect(
        busyProjectRoots(sessions: sessions, sendingSessionIds: {'loose'}),
        isEmpty,
      );
      expect(
        busyProjectRoots(sessions: sessions, sendingSessionIds: {}),
        isEmpty,
      );
    },
  );

  test(
    'hides the .crews chat-storage subtree from the file tree',
    () {
      ProjectFileEntry entry(String relPath, {bool isDir = false}) {
        return ProjectFileEntry.fromJson({
          'name': relPath.split('/').last,
          'path': '/tmp/project/$relPath',
          'rel_path': relPath,
          'depth': relPath.split('/').length - 1,
          'is_dir': isDir,
        });
      }

      final entries = [
        entry('lib', isDir: true),
        entry('lib/main.dart'),
        entry('.crews', isDir: true),
        entry('.crews/project.json'),
        entry('.crews/sessions/abc.json'),
        entry('README.md'),
      ];

      final visible = visibleProjectFileEntries(entries);
      expect(visible.map((e) => e.relPath), [
        'lib',
        'lib/main.dart',
        'README.md',
      ]);
      expect(projectFileEntryIsHidden(entries[2]), isTrue);
      expect(projectFileEntryIsHidden(entries[4]), isTrue);
      expect(projectFileEntryIsHidden(entries[0]), isFalse);
    },
  );

  test('worker dropdown shows the label prefix closed, plain names open', () {
    const labels = {'sonnet': 'Sonnet 5', 'opus': 'Opus'};
    expect(
      workerDropdownClosedLabel('Model', 'sonnet', labels),
      'Model Sonnet 5',
    );
    expect(workerDropdownClosedLabel('Model', 'haiku', labels), 'Model haiku');
    expect(workerDropdownItemLabel('sonnet', labels), 'Sonnet 5');
    expect(workerDropdownItemLabel('haiku', labels), 'haiku');
  });

  test('opening a project auto-focuses its newest chat, never steals focus '
      'from a chat already open, and stays put with no chats (v3.9.3)', () {
    final older = _session(
      'older',
      'Chat older',
      '2026-07-01T09:00:00-04:00',
      projectRoot: '/tmp/project',
      projectChat: true,
    );
    final newer = _session(
      'newer',
      'Chat newer',
      '2026-07-02T09:00:00-04:00',
      projectRoot: '/tmp/project',
      projectChat: true,
    );
    final loose = _session('loose', 'Loose', '2026-07-03T09:00:00-04:00');
    final sessions = [older, newer, loose];

    // Coming from an unrelated chat → land on the NEWEST project chat.
    expect(projectChatToAutoFocus(sessions, '/tmp/project', 'loose'), 'newer');
    // Already inside one of this project's chats (even the older one) →
    // don't yank focus.
    expect(projectChatToAutoFocus(sessions, '/tmp/project', 'older'), isNull);
    expect(projectChatToAutoFocus(sessions, '/tmp/project', 'newer'), isNull);
    // No chats yet → placeholder handles it.
    expect(projectChatToAutoFocus([loose], '/tmp/project', 'loose'), isNull);
    expect(projectChatToAutoFocus(sessions, '', 'loose'), isNull);
  });

  test(
    'live viewer panels: newest last, dedup, oldest evicted at 4 (v4.0.8)',
    () {
      var panels = <String>[];
      panels = nextAgentPanels(panels, '/p/a.py');
      panels = nextAgentPanels(panels, '/p/b.py');
      expect(panels, ['/p/a.py', '/p/b.py']);
      // Re-touching an open file moves it to newest, no duplicate.
      panels = nextAgentPanels(panels, '/p/a.py');
      expect(panels, ['/p/b.py', '/p/a.py']);
      // Fifth distinct file evicts the oldest.
      panels = nextAgentPanels(panels, '/p/c.py');
      panels = nextAgentPanels(panels, '/p/d.py');
      panels = nextAgentPanels(panels, '/p/e.py');
      expect(panels, ['/p/a.py', '/p/c.py', '/p/d.py', '/p/e.py']);
      expect(nextAgentPanels(panels, ''), panels);
    },
  );

  test('folding a directory hides its descendants but keeps its own row', () {
    ProjectFileEntry entry(String rel, {bool isDir = false, int depth = 0}) =>
        ProjectFileEntry.fromJson({
          'name': rel.split('/').last,
          'path': '/tmp/p/$rel',
          'rel_path': rel,
          'depth': depth,
          'is_dir': isDir,
        });
    final entries = [
      entry('src', isDir: true),
      entry('src/app.py', depth: 1),
      entry('src/deep', isDir: true, depth: 1),
      entry('src/deep/x.py', depth: 2),
      entry('docs', isDir: true),
      entry('docs/plan.md', depth: 1),
    ];
    // Nothing collapsed → everything shows.
    expect(collapsedTreeEntries(entries, {}).length, 6);
    // Collapsing src hides ALL its descendants (nested dirs included) but
    // keeps src's own row (the thing you click to reopen).
    expect(collapsedTreeEntries(entries, {'src'}).map((e) => e.relPath), [
      'src',
      'docs',
      'docs/plan.md',
    ]);
    // Unrelated folds don't interfere.
    expect(collapsedTreeEntries(entries, {'docs'}).map((e) => e.relPath), [
      'src',
      'src/app.py',
      'src/deep',
      'src/deep/x.py',
      'docs',
    ]);
  });

  test(
    'client filter restores last pick and never defaults to all (v4.0.4)',
    () {
      expect(agentFilterFromPreferences({}), 'claude');
      expect(agentFilterFromPreferences({'agent_filter': 'codex'}), 'codex');
      expect(agentFilterFromPreferences({'agent_filter': ''}), 'claude');
      // A deliberately saved 'all' is respected.
      expect(agentFilterFromPreferences({'agent_filter': 'all'}), 'all');
    },
  );

  test('session scope restores only Conversations/Projects; retired '
      'terminal/all scopes coerce to Conversations (v3.9.1)', () {
    expect(
      sessionScopeFromPreferences({'session_scope': 'project'}),
      'project',
    );
    expect(sessionScopeFromPreferences({'session_scope': 'all'}), 'primary');
    expect(
      sessionScopeFromPreferences({'session_scope': 'terminal'}),
      'primary',
    );
    expect(sessionScopeFromPreferences({}), 'primary');
    expect(sessionScopeFromPreferences({'session_scope': 'bogus'}), 'primary');
  });

  test(
    'filters actual projects by name or root without expanding chat counts',
    () {
      final projects = [
        const CrewsProject(
          id: 'game',
          name: 'Example Game',
          root: '/tmp/example-game',
          managed: false,
          chatCount: 19,
          latestSessionId: 'session-19',
          latestSessionTitle: 'Game chat 19',
          updatedAtIso: '',
        ),
        const CrewsProject(
          id: 'finder',
          name: 'File Finder',
          root: '/tmp/side-projects/finder',
          managed: false,
          chatCount: 3,
          latestSessionId: 'session-finder',
          latestSessionTitle: 'Finder chat',
          updatedAtIso: '',
        ),
      ];

      expect(filterCrewsProjects(projects, ''), hasLength(2));
      expect(filterCrewsProjects(projects, 'game').single.id, 'game');
      expect(filterCrewsProjects(projects, 'side-projects').single.id, 'finder');
      expect(filterCrewsProjects(projects, 'missing'), isEmpty);
    },
  );

  test('restores workspace tabs only for live sessions', () {
    final sessions = [
      _session('one', 'One', '2026-07-01T09:00:00-04:00'),
      _session('two', 'Two', '2026-07-01T10:00:00-04:00'),
    ];
    final tabs = [
      const CrewsWorkspaceTab(
        title: 'Missing',
        agent: 'claude',
        cwd: '/tmp',
        model: 'opus',
        effort: 'high',
        sessionId: 'missing',
      ),
      const CrewsWorkspaceTab(
        title: 'Two',
        agent: 'claude',
        cwd: '/tmp',
        model: 'opus',
        effort: 'high',
        sessionId: 'two',
      ),
      const CrewsWorkspaceTab(
        title: 'One',
        agent: 'claude',
        cwd: '/tmp',
        model: 'opus',
        effort: 'high',
        sessionId: 'one',
      ),
    ];

    expect(workspaceTabSessionIds(tabs, sessions), ['two', 'one']);
    expect(restoredActiveSessionId(tabs, sessions, 1), 'one');
    expect(restoredActiveSessionId(tabs, sessions, 99), 'one');
  });

  test('parses project memory snapshots', () {
    final snapshot = ProjectMemorySnapshot.fromJson({
      'root': '/tmp/project',
      'path': '/tmp/project/AGENT_STATE.md',
      'display_name': 'Project',
      'exists': true,
      'content': '# Agent State',
      'preferences': {
        'auto_update': 'smart',
        'note_taker': 'ollama',
        'inject_shared_state': false,
      },
    });

    expect(snapshot.title, 'Project');
    expect(snapshot.exists, isTrue);
    expect(snapshot.injectSharedState, isFalse);
    expect(snapshot.autoUpdateMode, 'smart');
    expect(snapshot.noteTaker, 'ollama');
  });

  test('parses project open results', () {
    final result = ProjectOpenResult.fromJson({
      'project': {
        'id': 'project-1',
        'name': 'Example App',
        'root': '/tmp/example-app',
        'managed': false,
        'chat_count': 4,
        'latest_session': {
          'session_id': 'session-1',
          'title': 'Example App 12',
          'updated_at': '2026-07-01T09:00:00-04:00',
        },
      },
      'session': {
        'id': 'session-1',
        'title': 'Example App 12',
        'agent': 'claude',
        'cwd': '/tmp/example-app',
        'project_root': '/tmp/example-app',
        'updated_at': '2026-07-01T09:00:00-04:00',
      },
      'projects': [
        {
          'id': 'project-1',
          'name': 'Example App',
          'root': '/tmp/example-app',
          'chat_count': 4,
        },
      ],
    });

    expect(result.project?.label, 'Example App');
    expect(result.project?.chatCount, 4);
    expect(result.project?.latestSessionId, 'session-1');
    expect(result.session?.projectRootOrCwd, '/tmp/example-app');
    expect(result.projects.single.root, '/tmp/example-app');
  });

  test('parses project file snapshots', () {
    final snapshot = ProjectFilesSnapshot.fromJson({
      'root': '/tmp/project',
      'display_name': 'Project',
      'truncated': true,
      'max_entries': 1200,
      'max_depth': 6,
      'entries': [
        {
          'name': 'lib',
          'path': '/tmp/project/lib',
          'rel_path': 'lib',
          'depth': 0,
          'is_dir': true,
        },
        {
          'name': 'main.dart',
          'path': '/tmp/project/lib/main.dart',
          'rel_path': 'lib/main.dart',
          'depth': 1,
          'is_dir': false,
          'size': 2048,
          'modified': 123,
          'is_text': true,
          'git_status': 'M',
        },
      ],
    });

    expect(snapshot.title, 'Project');
    expect(snapshot.truncated, isTrue);
    expect(snapshot.entries, hasLength(2));
    expect(snapshot.entries.first.isDir, isTrue);
    expect(snapshot.entries.last.relPath, 'lib/main.dart');
    expect(snapshot.entries.last.sizeLabel, '2 KB');
    expect(snapshot.entries.last.gitStatus, 'M');
    expect(snapshot.entries.last.previewAsText, isTrue);
  });

  test('parses worker jobs', () {
    final job = WorkerJob.fromJson({
      'id': 'job-1',
      'source_session_id': 'source-1',
      'session_id': 'worker-1',
      'title': 'Check imports',
      'prompt': 'Find broken imports',
      'agent': 'codex',
      'model': 'gpt-5.5',
      'effort': 'low',
      'status': 'queued',
      'updated_at': DateTime.now().toIso8601String(),
    });

    expect(job.id, 'job-1');
    expect(job.agent, 'codex');
    expect(job.agentLabel, 'Codex');
    expect(job.active, isTrue);
    expect(job.isBackground, isFalse);
  });

  test('parses key files', () {
    final keys = KeysFile.fromJson({
      'path': '~/keys_list.md',
      'store_path': '~/.config/crews/keys.json',
      'keys': [
        {'service': 'vercel', 'name': 'VERCEL_TOKEN', 'value': 'secret'},
      ],
    });

    expect(keys.path.endsWith('keys_list.md'), isTrue);
    expect(keys.keys.single.service, 'vercel');
    expect(keys.keys.single.name, 'VERCEL_TOKEN');
  });

  test('parses key env write results without a secret value', () {
    final result = KeyEnvWriteResult.fromJson({
      'service': 'OpenAI',
      'name': 'OPENAI_API_KEY',
      'target_path': '/tmp/project/.env',
      'env_name': 'OPENAI_API_KEY',
      'action': 'updated',
    });

    expect(result.service, 'OpenAI');
    expect(result.name, 'OPENAI_API_KEY');
    expect(result.targetPath, '/tmp/project/.env');
    expect(result.envName, 'OPENAI_API_KEY');
    expect(result.action, 'updated');
  });

  test('parses connector statuses', () {
    final connector = ConnectorStatus.fromJson({
      'name': 'google-drive',
      'url': 'https://example.test',
      'reachable': true,
      'authenticated': false,
      'requires_auth': true,
      'oauth_configured': true,
      'tool_count': 12,
    });

    expect(connector.label, 'Google Drive');
    expect(connector.reachable, isTrue);
    expect(connector.requiresAuth, isTrue);
    expect(connector.isGoogleWorkspace, isTrue);
    expect(connector.toolCount, 12);
  });

  test('parses client update statuses', () {
    final update = ClientUpdate.fromJson({
      'key': 'codex',
      'label': 'Codex',
      'installed': '2.7.1',
      'latest': '2.7.2',
      'up_to_date': false,
      'updated': false,
      'note': 'Installed through npm',
    });
    final result = ClientUpdateResult.fromJson({
      'ok': true,
      'message': 'updated',
      'installed': '2.7.2',
    });

    expect(update.key, 'codex');
    expect(update.upToDate, isFalse);
    expect(update.blocked, isFalse);
    expect(result.ok, isTrue);
    expect(result.installed, '2.7.2');
  });

  test('parses usage limit windows and unavailable telemetry', () {
    final claude = UsageLimits.fromJson({
      'agent_key': 'claude',
      'provider': 'Claude',
      'windows': [
        {
          'label': '5h',
          'used_percent': 100,
          'reset': 'Jul 2, 7:29pm',
          'purpose': 'Current session',
        },
        {
          'label': 'week',
          'used_percent': 45.4,
          'reset': 'Jul 6, 12:59pm',
          'purpose': 'Current week (all models)',
        },
      ],
    });
    final gemini = UsageLimits.fromJson({
      'agent_key': 'gemini',
      'provider': 'Gemini',
      'windows': [],
      'error': 'This client does not expose account-limit telemetry.',
    });

    expect(claude.agentKey, 'claude');
    expect(claude.windows.first.roundedPercent, 100);
    expect(claude.windows.first.displayLabel, 'Current session');
    expect(claude.compactLabel, '5h maxed · week 45%');
    expect(claude.tooltipLabel, contains('5h: maxed out'));
    expect(claude.tooltipLabel, contains('week: 45% used'));
    expect(claude.tone, const Color(0xFFFF4242));
    expect(gemini.compactLabel, 'Unavailable');
    expect(gemini.error, contains('does not expose'));
  });

  test('maps sessions to usage limit providers', () {
    final codex = CrewsSession.fromJson({
      'id': 'codex-session',
      'title': 'Codex',
      'agent': 'codex',
      'backend': {'model': 'gpt-5.5'},
    });
    final claude = CrewsSession.fromJson({
      'id': 'claude-session',
      'title': 'Claude',
      'agent': 'custom-fable',
      'backend': {'model': 'opus'},
    });
    final ollama = CrewsSession.fromJson({
      'id': 'local-session',
      'title': 'Local',
      'agent': 'ollama',
      'backend': {'model': 'qwen3:8b'},
    });

    expect(usageLimitsAgentKeyForSession(codex), 'codex');
    expect(usageLimitsAgentKeyForSession(claude), 'claude');
    expect(usageLimitsAgentKeyForSession(ollama), 'ollama');
  });

  test(
    'context stays orange until truly full, then turns red and offers handoff',
    () {
      final ready = CrewsSession.fromJson({
        'id': 'ready',
        'title': 'Ready',
        'agent': 'claude',
        'context': {'percent': 70},
      });
      final rounded = CrewsSession.fromJson({
        'id': 'rounded',
        'title': 'Rounded',
        'agent': 'claude',
        'context': {'percent': 99.6},
      });
      final full = CrewsSession.fromJson({
        'id': 'full',
        'title': 'Full',
        'agent': 'claude',
        'context': {'percent': 100},
      });

      expect(ready.contextDotColor, const Color(0xFFFF8A2A));
      expect(rounded.contextRounded, 100);
      expect(rounded.contextIsFull, isFalse);
      expect(rounded.contextDotColor, const Color(0xFFFF8A2A));
      expect(
        showContextHandoffButton(rounded, onHandoffAvailable: true),
        isFalse,
      );
      expect(full.contextIsFull, isTrue);
      expect(full.contextDotColor, const Color(0xFFFF4242));
      expect(showContextHandoffButton(full, onHandoffAvailable: true), isTrue);
      expect(
        showContextHandoffButton(full, onHandoffAvailable: false),
        isFalse,
      );
    },
  );

  test('context use fills the existing composer divider without overflow', () {
    expect(contextLimitFillFraction(0), 0);
    expect(contextLimitFillFraction(42), 0.42);
    expect(contextLimitFillFraction(100), 1);
    expect(contextLimitFillFraction(-5), 0);
    expect(contextLimitFillFraction(130), 1);
  });

  test(
    'close warning uses live work and falls back to last confirmed work',
    () {
      expect(
        exitBusySessionIds(
          localSessionIds: const ['local'],
          lastKnownBridgeSessionIds: const ['cached'],
          liveBridgeSessionIds: const ['live'],
        ),
        {'local', 'live'},
      );
      expect(
        exitBusySessionIds(
          localSessionIds: const [],
          lastKnownBridgeSessionIds: const ['cached'],
        ),
        {'cached'},
      );
      expect(
        exitBusySessionIds(
          localSessionIds: const [],
          lastKnownBridgeSessionIds: const ['stale'],
          liveBridgeSessionIds: const [],
        ),
        isEmpty,
      );
    },
  );

  test('normalizes custom client forms without dropping raw fields', () {
    final client = CustomClient.fromForm(
      existing: CustomClient.fromJson({
        'key': 'custom-old',
        'label': 'Old',
        'command': 'old',
        'backend': 'local-tools',
      }),
      key: '',
      label: 'My CLI',
      command: 'my-cli --prompt {prompt}',
      model: 'opus',
      persistent: true,
      idleTimeoutSeconds: 2,
      firstByteTimeoutSeconds: 90,
      responseTimeoutSeconds: 300,
    );
    final json = client.toJson();

    expect(client.key, 'custom-my-cli');
    expect(json['backend'], 'local-tools');
    expect(json['command'], 'my-cli --prompt {prompt}');
    expect(json['persistent'], isTrue);
  });

  test('custom client forms reject credentials embedded in commands', () {
    CustomClient build(String command) => CustomClient.fromForm(
      existing: null,
      key: 'custom-test',
      label: 'Test',
      command: command,
      model: '',
      persistent: false,
      idleTimeoutSeconds: null,
      firstByteTimeoutSeconds: null,
      responseTimeoutSeconds: null,
    );

    expect(() => build('my-cli --api-key sk-secret'), throwsStateError);
    expect(() => build('my-cli --client-secret=secret'), throwsStateError);
    expect(
      () => build('my-cli https://example.test?api_key=secret'),
      throwsStateError,
    );
    expect(
      () => build('curl -H"Authorization: Bearer secret" example.test'),
      throwsStateError,
    );
    expect(() => build('OPENAI_API_KEY=sk-secret my-cli'), throwsStateError);
    expect(() => build('my-cli --token=secret'), throwsStateError);
    expect(build('my-cli --model {model}').command, 'my-cli --model {model}');
  });

  test('client path guidance covers common desktop PATH gaps', () {
    expect(clientPathDiscoveryGuidance, contains('Volta'));
    expect(clientPathDiscoveryGuidance, contains('asdf'));
    expect(clientPathDiscoveryGuidance, contains('mise'));
    expect(clientPathDiscoveryGuidance, contains('Snap'));
    expect(clientPathDiscoveryGuidance, contains('/snap/bin'));
  });

  test('onboarding distinguishes installed Ollama from a ready model', () {
    const installed = AgentOption(
      key: 'ollama',
      label: 'Ollama',
      agent: 'local',
      models: ['Default'],
      efforts: ['Default'],
      defaultModel: 'Default',
      defaultEffort: 'Default',
      connected: true,
      local: true,
    );
    const ready = AgentOption(
      key: 'ollama',
      label: 'Ollama',
      agent: 'local',
      models: ['qwen3:8b', 'gemma3:4b'],
      efforts: ['Default'],
      defaultModel: 'qwen3:8b',
      defaultEffort: 'Default',
      connected: true,
      local: true,
    );

    final installedStatus = onboardingClientStatus(installed);
    final readyStatus = onboardingClientStatus(ready);
    expect(installedStatus.kind, ClientSetupKind.attention);
    expect(installedStatus.label, contains('pull a model'));
    expect(readyStatus.kind, ClientSetupKind.ready);
    expect(readyStatus.label, 'Ready · 2 models');
    expect(onboardingClientStatus(null).kind, ClientSetupKind.missing);
  });

  test('builds relay drafts from explicit target markers', () {
    final target = CrewsSession.fromJson({
      'id': 'codex-session',
      'title': 'Codex Impl',
      'agent': 'codex',
    });
    const message = CrewsMessage(
      id: 'm1',
      role: 'assistant',
      agent: 'claude',
      content:
          'That is a better model.\n\nTell Codex this:\n\n- Build the overlay.\n- No broker changes.',
    );

    expect(relayHintedTargetAgent(message.content), 'codex');
    expect(
      relayBodyForTarget(message.content, 'codex'),
      '- Build the overlay.\n- No broker changes.',
    );
    expect(
      relayDraftText(target: target, message: message),
      '- Build the overlay.\n- No broker changes.',
    );
    expect(relayBodyForTarget('Plain answer', 'claude'), 'Plain answer');
  });

  test('a relay draft never includes folded-away earlier turns', () {
    // Same bug fixed for the bubble's Copy button (2026-09-10), found while
    // building Relay Mode: relayDraftText read message.content raw, which
    // is every earlier turn folded behind "said N things before this", not
    // just the current reply.
    final target = CrewsSession.fromJson({
      'id': 'codex-session',
      'title': 'Codex Impl',
      'agent': 'codex',
    });
    const message = CrewsMessage(
      id: 'm1',
      role: 'assistant',
      agent: 'claude',
      content:
          'Checking the build log now.\n\n'
          'Found the failing step.\n\n'
          'Complete: the build is fixed.\nFound: a bad import.\nNext: rerun CI.',
    );
    expect(
      relayDraftText(target: target, message: message),
      'Complete: the build is fixed.\nFound: a bad import.\nNext: rerun CI.',
      reason: 'the folded-away progress notes must not be relayed',
    );
  });

  test('formats attachment names', () {
    expect(attachmentNameForTest('/tmp/project/report.md'), 'report.md');
    expect(attachmentNameForTest(r'C:\tmp\image.png'), 'image.png');
    expect(attachmentNameForTest(''), 'attachment');
  });

  test('file dropping stays enabled while the current turn works', () {
    // Running state is intentionally not a gate. A dropped file belongs to
    // the draft and can be sent with the next queued message.
    expect(
      composerAcceptsFileDrop(
        enabled: true,
        selected: true,
        pickingAttachments: false,
      ),
      isTrue,
    );
  });

  test('file dropping still blocks inactive or already-picking composers', () {
    expect(
      composerAcceptsFileDrop(
        enabled: false,
        selected: true,
        pickingAttachments: false,
      ),
      isFalse,
    );
    expect(
      composerAcceptsFileDrop(
        enabled: true,
        selected: false,
        pickingAttachments: false,
      ),
      isFalse,
    );
    expect(
      composerAcceptsFileDrop(
        enabled: true,
        selected: true,
        pickingAttachments: true,
      ),
      isFalse,
    );
  });

  // ---- Cross-session-contamination regression tests (docs/SESSION_TURN_-
  // CONTRACT.md §3 and §5; assessment C-02, C-03/H-02, C-04) -----------------

  test(
    'stream-event routing goes to the owning session, not whatever is visible',
    () {
      // Session A is mid-answer while B is the one on screen — a delta/work
      // event for A must land in A's own cache entry, and must NOT report
      // "mirror into the visible fields" since B, not A, is active.
      expect(
        sessionEventTargetsVisibleSession('session-a', 'session-b'),
        isFalse,
      );
      expect(
        sessionEventTargetsVisibleSession('session-a', 'session-a'),
        isTrue,
      );

      const cache = <String, SessionContentEntry>{};
      final aMessages = [
        const CrewsMessage(id: 'local-agent-1', role: 'assistant', content: ''),
      ];
      final aNext = nextSessionContentEntry(
        cache['session-a'],
        messages: aMessages,
      );
      // B's entry is untouched by A's update — no cross-contamination.
      expect(cache.containsKey('session-b'), isFalse);
      expect(aNext.$1, aMessages);

      // A's streamed delta replaces A's own placeholder…
      final updatedA = replaceStreamingAssistantMessages(
        aNext.$1,
        'partial answer for A',
        'running',
      );
      expect(updatedA.single.content, 'partial answer for A');

      // …and applying the same delta content against B's (separate, empty)
      // message list must have no effect on B — proving routing by session
      // id, never by "whatever is currently displayed".
      final bMessages = <CrewsMessage>[];
      final updatedB = replaceStreamingAssistantMessages(
        bMessages,
        'partial answer for A',
        'running',
      );
      expect(updatedB, isEmpty);
    },
  );

  test('live usage snapshots land on the RUNNING streaming bubble and later '
      'deltas never wipe them (v3.8.7 — tokens count up during the turn)', () {
    var messages = [
      const CrewsMessage(id: 'local-agent-1', role: 'assistant', content: ''),
    ];

    // Mid-turn `usage` snapshot: tokens attach while status is still
    // 'running' — the bubble no longer waits for Done to show them.
    messages = replaceStreamingAssistantMessages(
      messages,
      'partial story…',
      'running',
      inputTokens: 2,
      outputTokens: 150,
      cacheReadTokens: 23000,
    );
    expect(messages.single.status, 'running');
    expect(messages.single.inputTokens, 2);
    expect(messages.single.outputTokens, 150);
    expect(
      formatTokenSummary(
        inputTokens: messages.single.inputTokens,
        outputTokens: messages.single.outputTokens,
      ),
      '2 in · 150 out',
    );

    // A later text delta passes no token fields — the counts must survive.
    messages = replaceStreamingAssistantMessages(
      messages,
      'partial story… more text',
      'running',
    );
    expect(messages.single.inputTokens, 2);
    expect(messages.single.outputTokens, 150);

    // Next snapshot overwrites with the newer running totals.
    messages = replaceStreamingAssistantMessages(
      messages,
      'partial story… more text',
      'running',
      inputTokens: 4,
      outputTokens: 420,
    );
    expect(messages.single.outputTokens, 420);
  });

  test(
    'session switch view starts empty/loading when uncached, never inherits the previous session',
    () {
      // Uncached target: must be empty + "Loading session", never the leftover
      // content from whatever was on screen before the switch.
      final uncached = sessionSwitchViewState(null, (m) => m);
      expect(uncached.messages, isEmpty);
      expect(uncached.workLog, isEmpty);
      expect(uncached.artifacts, isEmpty);
      expect(uncached.status, 'Loading session');

      // Cached target: shows its own content, sanitized, and "Connected".
      final cachedMessages = [
        const CrewsMessage(
          id: 'm1',
          role: 'assistant',
          content: 'hi',
          status: 'running',
        ),
      ];
      var sanitizeCalledWith = const <CrewsMessage>[];
      final cached = sessionSwitchViewState(
        (cachedMessages, const <WorkLogEntry>[], const <ArtifactEntry>[]),
        (m) {
          sanitizeCalledWith = m;
          return m
              .map((message) => message.copyWith(status: 'interrupted'))
              .toList();
        },
      );
      expect(sanitizeCalledWith, cachedMessages);
      expect(cached.messages.single.status, 'interrupted');
      expect(cached.status, 'Connected');
    },
  );

  test('composer draft and attachments survive switching away and back', () {
    // Nothing staged yet for a session → empty draft, not an inherited one.
    expect(draftTextForSession(const {}, 'session-a'), '');
    expect(draftAttachmentsForSession(const {}, 'session-a'), isEmpty);

    // Stash A's draft (simulating switching away from A to B)…
    final textBySession = <String, String>{'session-a': 'a half-typed prompt'};
    final attachmentsBySession = <String, List<String>>{
      'session-a': ['/tmp/plan.md'],
    };

    // …B has never staged anything, so switching to B must show a blank
    // composer, not A's draft.
    expect(draftTextForSession(textBySession, 'session-b'), '');
    expect(
      draftAttachmentsForSession(attachmentsBySession, 'session-b'),
      isEmpty,
    );

    // Switching back to A restores exactly what was staged.
    expect(
      draftTextForSession(textBySession, 'session-a'),
      'a half-typed prompt',
    );
    expect(draftAttachmentsForSession(attachmentsBySession, 'session-a'), [
      '/tmp/plan.md',
    ]);
  });

  test('failed send restores original text without losing newer typing', () {
    expect(
      mergeFailedComposerText(failedText: 'original prompt', currentText: ''),
      'original prompt',
    );
    expect(
      mergeFailedComposerText(
        failedText: 'original prompt',
        currentText: 'newer draft',
      ),
      'original prompt\n\nnewer draft',
    );
    expect(
      mergeFailedComposerText(
        failedText: 'original prompt',
        currentText: 'original prompt',
      ),
      'original prompt',
    );
  });

  test('failed queued send returns the original item to the front', () {
    final failed = QueuedPrompt(
      prompt: 'retry me',
      attachments: ['/tmp/retry.md'],
      model: 'model-a',
      effort: 'high',
    );
    final later = QueuedPrompt(prompt: 'send later');

    final queue = requeueQueuedPromptAtFront(failed, [later]);

    expect(queue, hasLength(2));
    expect(queue.first, same(failed));
    expect(queue.first.prompt, 'retry me');
    expect(queue.first.attachments, ['/tmp/retry.md']);
    expect(queue.last, same(later));
  });

  test('manual file revisions survive preview and save parsing', () {
    final openedHash = List.filled(64, 'a').join();
    final savedHash = List.filled(64, 'b').join();
    final preview = ProjectFilePreview.fromJson({
      'content': 'before',
      'sha256': openedHash,
    });
    final saved = ProjectFileSaveResult.fromJson({
      'revertable': true,
      'sha256': savedHash,
    });

    expect(preview.sha256, openedHash);
    expect(saved.revertable, isTrue);
    expect(saved.sha256, savedHash);
  });

  test('composer draft store persists text and attachments by session', () {
    final directory = Directory.systemTemp.createTempSync('crews-drafts-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = ComposerDraftStore(path: '${directory.path}/drafts.json');

    store.write(
      textBySession: {'session-a': 'unfinished prompt'},
      attachmentsBySession: {
        'session-a': ['/tmp/plan.md'],
        'session-b': ['/tmp/image.png'],
      },
    );

    final restored = store.read();
    expect(restored.textBySession, {'session-a': 'unfinished prompt'});
    expect(restored.attachmentsBySession, {
      'session-a': ['/tmp/plan.md'],
      'session-b': ['/tmp/image.png'],
    });

    store.write(textBySession: const {}, attachmentsBySession: const {});
    expect(store.read().textBySession, isEmpty);
    expect(store.read().attachmentsBySession, isEmpty);
  });

  // ---- Per-session send-gating regression tests (docs/SESSION_TURN_CON-
  // TRACT.md §4; fixes: sending in one session used to queue sends in every
  // OTHER session too, because the old `_sending` gate was a single global
  // bool instead of a per-session set). `isSendingSession` is the exact pure
  // predicate `_sendPrompt`/`_sendPromptToSession` gate on (`_isSending`).

  test(
    'send to a different session while one session is sending is NOT queued',
    () {
      // Session A has a turn running; a send aimed at session B (e.g. a
      // freshly-opened tab) must be delivered immediately, not queued, even
      // though A is busy — different sessions serialize independently.
      final sending = <String>{'session-a'};
      expect(isSendingSession(sending, 'session-b'), isFalse);
    },
  );

  test('send to the session that is already sending IS queued', () {
    // Sending again into the SAME session that has a turn running must still
    // queue — that half of the contract (same-session serialization) is
    // unchanged by the per-session fix.
    final sending = <String>{'session-a'};
    expect(isSendingSession(sending, 'session-a'), isTrue);
  });

  test('a turn still running after the window reopened IS queued', () {
    expect(
      isSessionBusy(
        localSessionIds: const {},
        bridgeSessionIds: const {'session-a'},
        sessionId: 'session-a',
      ),
      isTrue,
    );
    expect(
      isSessionBusy(
        localSessionIds: const {},
        bridgeSessionIds: const {'session-a'},
        sessionId: 'session-b',
      ),
      isFalse,
    );
  });

  test(
    "a turn's own completion clears only its own session, never a sibling's",
    () {
      // Two turns running concurrently (A and C). A's stream finishes and its
      // `finally` block removes ONLY 'session-a' — C must still read as
      // sending afterward, proving one session's completion can't wedge or
      // clear a different, still-running session.
      final sending = <String>{'session-a', 'session-c'};
      sending.remove('session-a');
      expect(isSendingSession(sending, 'session-a'), isFalse);
      expect(isSendingSession(sending, 'session-c'), isTrue);

      // Mid-stream rename migration (branch/checkpoint detach): the entry
      // must move with the id, not duplicate or vanish, so the eventual
      // `finally` (which by then tracks the renamed id) clears the right one.
      final renaming = <String>{'session-a'};
      renaming.remove('session-a');
      renaming.add('session-a-renamed');
      expect(isSendingSession(renaming, 'session-a'), isFalse);
      expect(isSendingSession(renaming, 'session-a-renamed'), isTrue);
    },
  );

  test(
    'sending from a project chat stays on the project pane; every other send still jumps to Conversation',
    () {
      final loose = _session('loose', 'Loose', '2026-07-01T09:00:00-04:00');
      final projectChat = _session(
        'proj-chat',
        'Project Chat',
        '2026-07-01T10:00:00-04:00',
        projectChat: true,
        projectId: 'proj-1',
      );
      expect(sendShouldSwitchToConversationPane(loose), isTrue);
      expect(sendShouldSwitchToConversationPane(projectChat), isFalse);
    },
  );

  // ---- Arriving text must never move the view ------------------------------
  //
  // Asked for in these words: "please dont ever let crews shoot text up when new
  // text is recieved". `shouldFollowStream` no longer gates scrolling at all;
  // it decides only whether the jump-to-bottom arrow is showing. The tests
  // below are written in those terms so the next person cannot mistake it for
  // a follow-the-stream switch and wire it back up to the scroll.

  test('sitting at the bottom → the arrow is hidden, nothing is below', () {
    expect(shouldFollowStream(0), isTrue);
    expect(shouldFollowStream(39), isTrue);
    expect(shouldFollowStream(kFollowStreamTolerancePx), isTrue);
  });

  test('content below the fold → the arrow shows', () {
    expect(shouldFollowStream(41), isFalse);
    expect(shouldFollowStream(500), isFalse);
  });

  test('text arriving while parked at the bottom reveals the arrow, and moves '
      'nothing on its own', () {
    // Parked at the bottom: nothing below, so no arrow.
    expect(shouldFollowStream(0), isTrue);

    // A reply streams in. The view does NOT move, so the reader is now that
    // much above the bottom and the arrow has to appear — which is the only
    // reason the predicate is recomputed after a streaming frame at all.
    const grownBy = 220.0;
    expect(shouldFollowStream(grownBy), isFalse);
  });

  test('jump-to-bottom pill tap returns to the bottom, which re-follows', () {
    // Scrolled up mid-stream: not following, pill would be visible.
    var distanceFromBottom = 500.0;
    expect(shouldFollowStream(distanceFromBottom), isFalse);

    // Tapping the pill animates the controller to maxScrollExtent, so the
    // distance from bottom collapses to 0 — follow-mode re-engages.
    distanceFromBottom = 0;
    expect(shouldFollowStream(distanceFromBottom), isTrue);
  });

  test(
    'manually scrolling back to the bottom re-engages follow the same way',
    () {
      // Same predicate as the pill — proves "scroll back down manually" and
      // "tap the pill" converge on the identical follow decision, matching
      // the ported Tkinter rule (no separate code path for the two).
      expect(shouldFollowStream(45), isFalse); // still scrolled up
      expect(shouldFollowStream(10), isTrue); // back within tolerance
    },
  );

  test('jump-to-bottom pill visibility follows the exact NOT-following '
      'predicate — hidden at the bottom, shown once scrolled away, hidden '
      'again the instant it returns', () {
    bool jumpButtonVisible(double distanceFromBottom) =>
        !shouldFollowStream(distanceFromBottom);

    // At the bottom: hidden.
    expect(jumpButtonVisible(0), isFalse);
    // Scrolls up past tolerance: shown.
    expect(jumpButtonVisible(200), isTrue);
    // Scrolls back to the bottom (manually or via the pill): hidden
    // again — never lingers once follow-mode is back on.
    expect(jumpButtonVisible(0), isFalse);
  });

  // ---- v3.8.2: streaming scroll-anchor regression tests (owner: "scroll
  // jumps way too high... jumping half way up the article" while scrolled up
  // mid-stream). `anchoredScrollPixels` is the pure predicate
  // `_scrollConversationToEnd`/Terminal's poll-scroll restore to, instead of
  // trusting whatever ListView's own item-extent estimate landed on.

  // Found 2026-09-08 while checking the July "project tab chat is broken"
  // note: the project pane — the one actually worked in — was the only
  // conversation never told a reply had landed, so its jump-to-bottom pill
  // showed in the plain "scrolled up" colour and never lit up.
  test('every conversation on screen is told when a reply lands below', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      RegExp(r'hasNewBelow: _unreadReplyBelow').allMatches(main).length,
      2,
      reason: 'the project pane or the main pane lost its unread wiring',
    );
  });

  // Reported 2026-09-08: "Crews just made the mistake of pushing my message
  // when i was in the middle of it as claude gave a new response... I simply
  // want it to stay where it's at and produce the down arrow."
  //
  // Arriving text already held still, but a FINISHED turn re-fetches the
  // authoritative transcript through _loadSession, and that path jumped to the
  // bottom unconditionally — so the last thing a turn did was yank the view.
  test('a refresh of the session already on screen does not jump to the '
      'bottom; only opening a different one does', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main.contains('final openingAnother = _activeSessionId != id;'),
      isTrue,
    );
    expect(
      main.contains('_scrollConversationToEnd(force: openingAnother)'),
      isTrue,
    );
    // And the only unconditional jump left is the one the reader causes by
    // sending something.
    expect(RegExp(r'_scrollConversationToEnd\(\);').allMatches(main).length, 1);
  });

  test('anchored pixels are restored exactly when within the new bounds', () {
    expect(anchoredScrollPixels(320, 900), 320);
    expect(anchoredScrollPixels(0, 900), 0);
  });

  test('anchored pixels clamp to the new maxScrollExtent if content somehow '
      'shrank below the previous position', () {
    expect(anchoredScrollPixels(500, 300), 300);
  });

  // ---- v3.8.2: turn-status honesty tests (owner: stale "Working…" badge —
  // repro: turn status 'cancelled' on disk but the bubble stayed "Working…"
  // forever). `turnTerminalStatus` is the pure predicate the stream loop's
  // post-loop status uses instead of hardcoding 'completed'.

  test('done.status is used verbatim when the backend sent one', () {
    expect(turnTerminalStatus('completed'), 'completed');
    expect(turnTerminalStatus('cancelled'), 'cancelled');
    expect(turnTerminalStatus('error'), 'error');
    expect(turnTerminalStatus('  Cancelled  '), 'cancelled');
  });

  test('no done event + this client asked to /stop → honestly falls back to '
      'cancelled, never completed', () {
    expect(turnTerminalStatus(null, stopRequested: true), 'cancelled');
    expect(turnTerminalStatus('', stopRequested: true), 'cancelled');
  });

  test('no done event + no stop requested → falls back to completed '
      '(historical normal-close behavior)', () {
    expect(turnTerminalStatus(null, stopRequested: false), 'completed');
    expect(turnTerminalStatus(null), 'completed');
  });

  test('CrewsMessage.statusLabel maps cancelled/interrupted statuses honestly '
      'instead of leaving a stale "Working" badge', () {
    const cancelled = CrewsMessage(
      id: 'a',
      role: 'assistant',
      content: 'partial answer',
      status: 'cancelled',
    );
    const interrupted = CrewsMessage(
      id: 'b',
      role: 'assistant',
      content: 'partial answer',
      status: 'interrupted',
    );
    const running = CrewsMessage(
      id: 'c',
      role: 'assistant',
      content: '',
      status: 'running',
    );
    expect(cancelled.statusLabel, 'Cancelled');
    expect(interrupted.statusLabel, 'Cancelled');
    expect(running.statusLabel, 'Working');
  });

  // ---- v3.8.2: elapsed-timer formatting tests (owner: "running turn shows
  // no elapsed time").

  test('formatElapsed renders mm:ss, zero-padding seconds', () {
    expect(formatElapsed(Duration.zero), '0:00');
    expect(formatElapsed(const Duration(seconds: 7)), '0:07');
    expect(formatElapsed(const Duration(seconds: 59)), '0:59');
    expect(formatElapsed(const Duration(seconds: 60)), '1:00');
    expect(formatElapsed(const Duration(minutes: 12, seconds: 3)), '12:03');
  });

  test('formatElapsed clamps a negative duration to 0:00', () {
    expect(formatElapsed(const Duration(seconds: -5)), '0:00');
  });

  // ---- v3.8.2: token-count formatting tests (owner: "no live token count
  // on turn" — display must stay subtle/compact: "1.2k in · 450 out").

  test('formatTokenCount shows exact values under 1000', () {
    expect(formatTokenCount(0), '0');
    expect(formatTokenCount(450), '450');
    expect(formatTokenCount(999), '999');
  });

  test('formatTokenCount abbreviates to one decimal "k" at 1000+', () {
    expect(formatTokenCount(1000), '1k');
    expect(formatTokenCount(1200), '1.2k');
    expect(formatTokenCount(1250), '1.3k'); // rounds, doesn't truncate
    expect(formatTokenCount(15000), '15k');
  });

  test('formatTokenSummary joins in/out with a middle dot, omitting a missing '
      'or zero side entirely', () {
    expect(
      formatTokenSummary(inputTokens: 1200, outputTokens: 450),
      '1.2k in · 450 out',
    );
    expect(formatTokenSummary(inputTokens: null, outputTokens: 450), '450 out');
    expect(
      formatTokenSummary(inputTokens: 1200, outputTokens: null),
      '1.2k in',
    );
    expect(formatTokenSummary(inputTokens: 0, outputTokens: 0), '');
    expect(formatTokenSummary(), '');
  });

  // ---- v3.8.2: queue "Send now" / Interrupt gating tests. The dialog's
  // enabled/disabled decisions are driven by the same `isSendingSession`
  // predicate already covered above — these confirm the specific busy/idle
  // truth table `_fireQueuedPromptNow`'s interrupt-then-send path and the
  // Interrupt button rely on.

  test('Interrupt is only actionable while the session truly has a running '
      'turn — disabled (not dead) once it clears', () {
    final sending = <String>{'session-a'};
    expect(isSendingSession(sending, 'session-a'), isTrue);
    sending.remove('session-a');
    expect(isSendingSession(sending, 'session-a'), isFalse);
  });

  // ---- v3.8.4: composer usage/cost strip — pure helper tests. Covers
  // pricing math per model, formatting, accumulation across turns, and the
  // unknown-model fallback (owner: "input cost, inference cost, and output
  // cost and any tool cost... all display at the bottom under the text box
  // as it's happening").

  group('TurnUsageSnapshot', () {
    test('isEmpty is true only when every field is zero', () {
      expect(const TurnUsageSnapshot().isEmpty, isTrue);
      expect(const TurnUsageSnapshot(inputTokens: 1).isEmpty, isFalse);
      expect(const TurnUsageSnapshot(cacheReadTokens: 1).isEmpty, isFalse);
      expect(const TurnUsageSnapshot(outputTokens: 1).isEmpty, isFalse);
      expect(const TurnUsageSnapshot(toolCalls: 1).isEmpty, isFalse);
      // model-only, everything else zero — still "empty" for display purposes.
      expect(const TurnUsageSnapshot(model: 'sonnet').isEmpty, isTrue);
    });

    test('copyWith replaces only the given fields', () {
      const base = TurnUsageSnapshot(
        inputTokens: 10,
        cacheReadTokens: 20,
        outputTokens: 30,
        toolCalls: 1,
        model: 'opus',
      );
      final updated = base.copyWith(toolCalls: 2);
      expect(updated.toolCalls, 2);
      expect(updated.inputTokens, 10);
      expect(updated.cacheReadTokens, 20);
      expect(updated.outputTokens, 30);
      expect(updated.model, 'opus');
    });
  });

  group('accumulateUsage', () {
    test('adds every numeric field across two turns', () {
      const first = TurnUsageSnapshot(
        inputTokens: 100,
        cacheReadTokens: 10,
        outputTokens: 50,
        toolCalls: 1,
        model: 'sonnet',
      );
      const second = TurnUsageSnapshot(
        inputTokens: 200,
        cacheReadTokens: 5,
        outputTokens: 75,
        toolCalls: 3,
      );
      final total = accumulateUsage(first, second);
      expect(total.inputTokens, 300);
      expect(total.cacheReadTokens, 15);
      expect(total.outputTokens, 125);
      expect(total.toolCalls, 4);
      // `second` has no model — keeps the running total's model rather than
      // blanking it out.
      expect(total.model, 'sonnet');
    });

    test('prefers the incoming turn\'s model when it has one', () {
      const total = TurnUsageSnapshot(model: 'sonnet');
      const turn = TurnUsageSnapshot(inputTokens: 1, model: 'opus');
      expect(accumulateUsage(total, turn).model, 'opus');
    });
  });

  group('sessionUsageTotalFromMessages / latestTurnUsageFromMessages', () {
    test(
      'sums only assistant messages, ignoring user messages and zero turns',
      () {
        final messages = [
          const CrewsMessage(id: 'u1', role: 'user', content: 'hi'),
          const CrewsMessage(
            id: 'a1',
            role: 'assistant',
            content: 'first',
            inputTokens: 100,
            outputTokens: 20,
            cacheReadTokens: 5,
            toolCallCount: 1,
            model: 'sonnet',
          ),
          // A turn with no usage recorded at all (e.g. errored before usage
          // arrived) must not contribute — and must not break the sum.
          const CrewsMessage(id: 'a2', role: 'assistant', content: 'no usage'),
          const CrewsMessage(
            id: 'a3',
            role: 'assistant',
            content: 'second',
            inputTokens: 300,
            outputTokens: 40,
            toolCallCount: 2,
            model: 'opus',
          ),
        ];

        final total = sessionUsageTotalFromMessages(messages);
        expect(total.inputTokens, 400);
        expect(total.outputTokens, 60);
        expect(total.cacheReadTokens, 5);
        expect(total.toolCalls, 3);
        // Most recent non-empty assistant turn's model wins the running total.
        expect(total.model, 'opus');
      },
    );

    test('returns an empty snapshot for a session with no assistant usage', () {
      final total = sessionUsageTotalFromMessages([
        const CrewsMessage(id: 'u1', role: 'user', content: 'hi'),
      ]);
      expect(total.isEmpty, isTrue);
    });

    test('latestTurnUsageFromMessages walks backward to the most recent '
        'non-empty assistant turn', () {
      final messages = [
        const CrewsMessage(
          id: 'a1',
          role: 'assistant',
          content: 'first',
          inputTokens: 100,
          outputTokens: 20,
          model: 'sonnet',
        ),
        const CrewsMessage(id: 'u2', role: 'user', content: 'more'),
        // Latest assistant turn has no usage yet (e.g. still streaming,
        // before its first `usage` event) — must skip back to the last
        // turn that actually has data, not return an empty snapshot.
        const CrewsMessage(id: 'a2', role: 'assistant', content: 'pending'),
      ];
      final latest = latestTurnUsageFromMessages(messages);
      expect(latest, isNotNull);
      expect(latest!.inputTokens, 100);
      expect(latest.model, 'sonnet');
    });

    test('latestTurnUsageFromMessages returns null when nothing qualifies', () {
      expect(latestTurnUsageFromMessages(const []), isNull);
      expect(
        latestTurnUsageFromMessages([
          const CrewsMessage(id: 'a1', role: 'assistant', content: 'pending'),
        ]),
        isNull,
      );
    });
  });

  group('modelPriceRates / isLocalFreeAgent (unknown-model fallback)', () {
    test(
      'matches the owner-specified Claude tiers by substring, case-insensitively',
      () {
        expect(modelPriceRates('opus')!.inputPerToken, closeTo(5 / 1e6, 1e-12));
        expect(
          modelPriceRates('claude-opus-4-8')!.outputPerToken,
          closeTo(25 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('SONNET')!.inputPerToken,
          closeTo(3 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('claude-sonnet-5')!.outputPerToken,
          closeTo(15 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('haiku')!.inputPerToken,
          closeTo(1 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('claude-haiku-4-5')!.outputPerToken,
          closeTo(5 / 1e6, 1e-12),
        );
      },
    );

    // v3.8.5: Fable (Claude Fable 5 / `claude-fable-5`) joins the priced
    // tiers at $10 in / $50 out per million — the owner's most expensive
    // tier, matching its "most capable" placement first in UI_MODEL_OPTIONS.
    test(
      'fable prices at \$10 in / \$50 out per million, matched by alias or full id',
      () {
        expect(
          modelPriceRates('fable')!.inputPerToken,
          closeTo(10 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('fable')!.outputPerToken,
          closeTo(50 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('FABLE')!.inputPerToken,
          closeTo(10 / 1e6, 1e-12),
        );
        expect(
          modelPriceRates('claude-fable-5')!.outputPerToken,
          closeTo(50 / 1e6, 1e-12),
        );
      },
    );

    test('cache-read rate is always 10% of the input rate', () {
      final rates = modelPriceRates('opus')!;
      expect(
        rates.cacheReadPerToken,
        closeTo(rates.inputPerToken * 0.1, 1e-15),
      );
      final fableRates = modelPriceRates('fable')!;
      expect(
        fableRates.cacheReadPerToken,
        closeTo(fableRates.inputPerToken * 0.1, 1e-15),
      );
    });

    test(
      'unrecognized or empty model strings fall back to null (no guessed price)',
      () {
        expect(modelPriceRates(''), isNull);
        expect(modelPriceRates('gpt-4o'), isNull);
        expect(modelPriceRates('qwen3-coder:30b'), isNull);
      },
    );

    test('isLocalFreeAgent matches local/ollama case-insensitively only', () {
      expect(isLocalFreeAgent('local'), isTrue);
      expect(isLocalFreeAgent('Ollama'), isTrue);
      expect(isLocalFreeAgent('claude'), isFalse);
      expect(isLocalFreeAgent('codex'), isFalse);
      expect(isLocalFreeAgent(''), isFalse);
    });
  });

  group('The tab and the view can never disagree (v4.3.3)', () {
    // Reported: "even though the conversations tab was selected a project was
    // in view... makes the app look buggy." Two sources of truth — initState
    // paints from a local boot file, _loadInitial sets the scope from the
    // bridge's saved preference — and when they disagreed the scope moved and
    // the pane stayed put.

    test('a project view is corrected when the scope is not Projects', () {
      expect(paneForScope('primary', 'project'), 'conversation');
      expect(paneForScope('terminal', 'project'), 'conversation');
      expect(paneForScope('all', 'project'), 'conversation');
    });

    test('the Projects scope keeps the project view', () {
      expect(paneForScope('project', 'project'), 'project');
    });

    test('other panes are left alone whatever the scope', () {
      for (final scope in ['primary', 'project', 'terminal', 'all']) {
        expect(paneForScope(scope, 'conversation'), 'conversation');
        expect(paneForScope(scope, 'delegate'), 'delegate');
        expect(paneForScope(scope, 'workers'), 'workers');
      }
    });

    test('it is stable — applying it twice changes nothing', () {
      final once = paneForScope('primary', 'project');
      expect(paneForScope('primary', once), once);
    });
  });

  group('Session totals (audit, v4.3.3)', () {
    test('cost adds across turns; plan usage does not', () {
      // Cost is a quantity — sum it. Plan usage is a level (share of the
      // window used so far) — adding it would be meaningless, so the latest
      // reading wins.
      const first = TurnUsageSnapshot(
        inputTokens: 100,
        outputTokens: 10,
        reportedCostUsd: 0.01,
        planUsedPercent: 1.0,
      );
      const second = TurnUsageSnapshot(
        inputTokens: 200,
        outputTokens: 20,
        reportedCostUsd: 0.02,
        planUsedPercent: 2.0,
      );
      final total = accumulateUsage(first, second);
      expect(total.inputTokens, 300);
      expect(total.outputTokens, 30);
      expect(total.reportedCostUsd, closeTo(0.03, 1e-9));
      expect(total.planUsedPercent, 2.0, reason: 'a level, not a sum');
    });

    test('turns with no reported cost leave the total unpriced', () {
      const a = TurnUsageSnapshot(inputTokens: 100, outputTokens: 10);
      const b = TurnUsageSnapshot(inputTokens: 200, outputTokens: 20);
      expect(accumulateUsage(a, b).reportedCostUsd, isNull);
    });

    test(
      'summing per-turn figures gives the session, not a compounded one',
      () {
        // The regression this guards: Codex used to report the thread's running
        // total on every turn. Summing those would compound — three turns of a
        // conversation that really used 300 tokens would read 600.
        const perTurn = [
          TurnUsageSnapshot(inputTokens: 100, outputTokens: 5),
          TurnUsageSnapshot(inputTokens: 100, outputTokens: 5),
          TurnUsageSnapshot(inputTokens: 100, outputTokens: 5),
        ];
        var total = const TurnUsageSnapshot();
        for (final turn in perTurn) {
          total = accumulateUsage(total, turn);
        }
        expect(total.inputTokens, 300);
        expect(total.outputTokens, 15);
      },
    );

    test('a session total reads the same fields a reloaded turn carries', () {
      final total = sessionUsageTotalFromMessages([
        CrewsMessage(
          id: 'a',
          role: 'assistant',
          content: 'ok',
          agent: 'claude',
          status: 'done',
          time: '',
          inputTokens: 10,
          outputTokens: 5,
          cacheReadTokens: 100,
          toolCallCount: 2,
          reportedCostUsd: 0.0184,
          model: 'haiku',
        ),
        CrewsMessage(
          id: 'b',
          role: 'assistant',
          content: 'ok',
          agent: 'claude',
          status: 'done',
          time: '',
          inputTokens: 20,
          outputTokens: 6,
          reportedCostUsd: 0.0209,
          model: 'haiku',
        ),
      ]);
      expect(total.inputTokens, 30);
      expect(total.outputTokens, 11);
      expect(total.cacheReadTokens, 100);
      expect(total.toolCalls, 2);
      expect(total.reportedCostUsd, closeTo(0.0393, 1e-9));
    });
  });

  group('Client-reported cost beats Crews\'s estimate (v4.3.3)', () {
    // Captured from a real `claude -p --output-format stream-json` run on
    // 2026-07-28 (haiku): the CLI reported total_cost_usd 0.0183976 for this
    // usage, while Crews's own table priced it at $0.0021 — 8.8x low, because
    // the 7,864 cache-CREATION tokens the estimate drops were the bulk of it.
    const claudeTurn = TurnUsageSnapshot(
      inputTokens: 10,
      cacheReadTokens: 17536,
      outputTokens: 65,
      model: 'haiku',
      reportedCostUsd: 0.0183976,
    );

    test('the reported figure is used verbatim, not recomputed', () {
      final estimate = estimateTurnCostUsd(agent: 'claude', usage: claudeTurn);
      expect(estimate.kind, CostEstimateKind.reported);
      expect(estimate.usd, closeTo(0.0183976, 1e-9));
    });

    test('what the old estimate would have shown, for contrast', () {
      final withoutReport = TurnUsageSnapshot(
        inputTokens: claudeTurn.inputTokens,
        cacheReadTokens: claudeTurn.cacheReadTokens,
        outputTokens: claudeTurn.outputTokens,
        model: claudeTurn.model,
      );
      final estimate = estimateTurnCostUsd(
        agent: 'claude',
        usage: withoutReport,
      );
      expect(estimate.kind, CostEstimateKind.priced);
      expect(estimate.usd, lessThan(0.003));
      // The gap is the whole point of preferring the reported number.
      expect(0.0183976 / estimate.usd, greaterThan(8));
    });

    test('an exact cost is not labelled an estimate', () {
      final exact = formatUsageStripLine(
        usage: claudeTurn,
        costLabel: r'$0.0184',
        costIsExact: true,
      );
      expect(exact, contains(r'$0.0184'));
      expect(exact, isNot(contains('Est.')));

      final estimated = formatUsageStripLine(
        usage: claudeTurn,
        costLabel: r'$0.0021',
      );
      expect(estimated, contains(r'Est. $0.0021'));
    });

    test('local agents stay free even when a cost is reported', () {
      final estimate = estimateTurnCostUsd(
        agent: 'local',
        usage: const TurnUsageSnapshot(model: 'qwen3:14b', reportedCostUsd: 5),
      );
      expect(estimate.kind, CostEstimateKind.freeLocal);
    });
  });

  group('Plan usage display (Codex, v4.3.3)', () {
    test('a plan-billed client shows its plan meter, not a made-up price', () {
      final line = formatUsageStripLine(
        usage: const TurnUsageSnapshot(
          inputTokens: 17001,
          cacheReadTokens: 16128,
          outputTokens: 77,
          model: 'gpt-5.6-sol',
          planUsedPercent: 1.0,
        ),
        costLabel: null,
      );
      expect(line, contains('Plan 1%'));
      expect(line, isNot(contains(r'$')));
    });

    test('a dollar figure wins when the client actually has rates', () {
      final line = formatUsageStripLine(
        usage: const TurnUsageSnapshot(
          inputTokens: 1000,
          outputTokens: 100,
          model: 'opus',
          planUsedPercent: 1.0,
        ),
        costLabel: r'$0.0075',
      );
      expect(line, contains(r'Est. $0.0075'));
      expect(line, isNot(contains('Plan')));
    });

    test('fractions keep a decimal so small movements are visible', () {
      expect(formatPlanPercent(0), '0%');
      expect(formatPlanPercent(0.4), '0.4%');
      expect(formatPlanPercent(1), '1%');
      expect(formatPlanPercent(2.25), '2.3%');
      expect(formatPlanPercent(37.5), '38%');
    });
  });

  group('Cost display (audit, v4.3.3)', () {
    test('Claude rates match the published per-million prices', () {
      // Verified against Anthropic's published pricing, 2026-07-28.
      expect(modelPriceRates('opus')!.inputPerToken * 1e6, closeTo(5, 0.001));
      expect(modelPriceRates('opus')!.outputPerToken * 1e6, closeTo(25, 0.001));
      expect(modelPriceRates('sonnet')!.inputPerToken * 1e6, closeTo(3, 0.001));
      expect(
        modelPriceRates('sonnet')!.outputPerToken * 1e6,
        closeTo(15, 0.001),
      );
      expect(modelPriceRates('haiku')!.inputPerToken * 1e6, closeTo(1, 0.001));
      expect(modelPriceRates('haiku')!.outputPerToken * 1e6, closeTo(5, 0.001));
      expect(modelPriceRates('fable')!.inputPerToken * 1e6, closeTo(10, 0.001));
      expect(
        modelPriceRates('fable')!.outputPerToken * 1e6,
        closeTo(50, 0.001),
      );
    });

    test('cache reads bill at a tenth of the input rate', () {
      final opus = modelPriceRates('opus')!;
      expect(opus.cacheReadPerToken, closeTo(opus.inputPerToken * 0.1, 1e-12));
    });

    test('a Codex turn shows tokens but never an invented dollar figure', () {
      // Codex's input_tokens INCLUDES its cached tokens, the opposite of
      // Claude's shape — pricing it with the Claude formula would count the
      // cached share twice. No rates exist for Codex, so nothing is priced.
      expect(modelPriceRates('gpt-5.6-sol'), isNull);
      final estimate = estimateTurnCostUsd(
        agent: 'codex',
        usage: const TurnUsageSnapshot(
          inputTokens: 48165,
          cacheReadTokens: 30208,
          outputTokens: 171,
          model: 'gpt-5.6-sol',
        ),
      );
      expect(estimate.kind, CostEstimateKind.unknown);
      expect(formatCostEstimate(estimate), isNull);
    });
  });

  group('AgentOption model names and per-model efforts (v4.3.3)', () {
    // The payload shape the bridge actually sends, for codex on a machine
    // with Codex 0.145 installed.
    AgentOption codex() => AgentOption.fromJson(const {
      'key': 'codex',
      'label': 'Codex',
      'agent': 'codex',
      'models': ['gpt-5.6-sol', 'gpt-5.5'],
      'model_labels': {'gpt-5.6-sol': 'GPT-5.6-Sol', 'gpt-5.5': 'GPT-5.5'},
      'efforts': ['ultra', 'max', 'xhigh', 'high', 'medium', 'low'],
      'efforts_by_model': {
        'gpt-5.6-sol': ['ultra', 'max', 'xhigh', 'high', 'medium', 'low'],
        'gpt-5.5': ['xhigh', 'high', 'medium', 'low'],
      },
      'model_source': 'dynamic',
      'default_model': 'gpt-5.6-sol',
      'default_effort': 'high',
    });

    test('shows the real product name but keeps the raw value', () {
      final option = codex();
      expect(option.labelForModel('gpt-5.6-sol'), 'GPT-5.6-Sol');
      // The value is what gets sent to the CLI and must be untouched.
      expect(option.models.first, 'gpt-5.6-sol');
    });

    test('an unlabelled model falls back to its raw name', () {
      final gemini = AgentOption.fromJson(const {
        'key': 'gemini',
        'agent': 'gemini',
        'models': ['gemini-3.1-pro-preview'],
        'model_source': 'dynamic',
      });
      expect(
        gemini.labelForModel('gemini-3.1-pro-preview'),
        'gemini-3.1-pro-preview',
      );
    });

    test('effort levels follow the model, not the agent', () {
      final option = codex();
      expect(option.effortsForModel('gpt-5.6-sol'), contains('ultra'));
      // gpt-5.5 has no ultra/max rung — offering one was the old bug.
      expect(option.effortsForModel('gpt-5.5'), isNot(contains('ultra')));
      expect(option.effortsForModel('gpt-5.5'), isNot(contains('max')));
    });

    test('a model the catalog said nothing about keeps the agent list', () {
      final option = codex();
      expect(option.effortsForModel('gpt-9.9-unknown'), option.efforts);
    });

    test('a model with no effort support offers only Default', () {
      final claude = AgentOption.fromJson(const {
        'key': 'claude',
        'agent': 'claude',
        'models': ['opus', 'haiku'],
        'efforts': ['max', 'high'],
        'efforts_by_model': {
          'opus': ['max', 'high'],
          'haiku': ['Default'],
        },
        'model_source': 'dynamic',
      });
      expect(claude.effortsForModel('haiku'), ['Default']);
    });

    test('Gemini shows the API-key/Enterprise label, stays keyed "gemini", '
        'and an unavailable entry stays classed as missing rather than '
        'disappearing (BUILD 24)', () {
      // The exact server-shaped payload for a still-installed but
      // unavailable Gemini CLI, per ui_agent_options_payload()/
      // build_model_discovery_agents().
      final unavailable = AgentOption.fromJson(const {
        'key': 'gemini',
        'label': 'Gemini CLI — API key / Enterprise',
        'agent': 'gemini',
        'models': ['Auto'],
        'efforts': ['Default'],
        'model_source': 'static',
        'connected': false,
      });
      expect(unavailable.label, 'Gemini CLI — API key / Enterprise');
      expect(unavailable.agent, 'gemini');
      expect(
        unavailable.connected,
        isFalse,
        reason:
            'an unavailable Gemini entry must stay classed as '
            'missing, not silently connected',
      );
      final unavailableStatus = onboardingClientStatus(unavailable);
      expect(unavailableStatus.kind, ClientSetupKind.missing);
      expect(unavailableStatus.label, 'Not found');

      final available = AgentOption.fromJson(const {
        'key': 'gemini',
        'label': 'Gemini CLI — API key / Enterprise',
        'agent': 'gemini',
        'models': ['gemini-3.1-pro-preview'],
        'model_source': 'dynamic',
      });
      expect(available.label, 'Gemini CLI — API key / Enterprise');
      expect(available.connected, isTrue);
    });

    test('a backup list is flagged so the UI can say so', () {
      expect(codex().modelsAreLive, isTrue);
      // Anything without an explicit source is treated as the backup — a
      // stale list must never be able to pass itself off as live.
      final unknown = AgentOption.fromJson(const {
        'key': 'codex',
        'agent': 'codex',
        'models': ['gpt-5.5'],
      });
      expect(unknown.modelsAreLive, isFalse);
      expect(AgentOption.fallbacks.first.modelsAreLive, isFalse);
    });
  });

  group('ModelCheck (Custom… box, v4.3.3)', () {
    test('rejects only a name checked against a real list and not found', () {
      const junk = ModelCheck(
        model: 'birdaloo',
        known: false,
        checkable: true,
        label: '',
        models: ['gpt-5.6-sol'],
      );
      expect(junk.rejected, isTrue);
    });

    test('accepts when there was nothing authoritative to check against', () {
      const unchecked = ModelCheck(
        model: 'birdaloo',
        known: true,
        checkable: false,
        label: '',
        models: [],
      );
      expect(unchecked.rejected, isFalse);
    });

    test('accepts a name the client does report', () {
      const real = ModelCheck(
        model: 'gpt-5.6-sol',
        known: true,
        checkable: true,
        label: 'GPT-5.6-Sol',
        models: ['gpt-5.6-sol'],
      );
      expect(real.rejected, isFalse);
    });
  });

  group('mergeAgentOptionsWithFallback (self-updating dropdowns, v3.8.5)', () {
    const claudeFallback = AgentOption(
      key: 'claude',
      label: 'Claude Code',
      agent: 'claude',
      models: ['fable', 'opus', 'sonnet', 'haiku'],
      efforts: ['Ultracode', 'max', 'xhigh', 'high', 'medium', 'low'],
      defaultModel: 'opus',
      defaultEffort: 'high',
      connected: true,
      local: false,
    );

    test('new work can launch only clients detected on this machine', () {
      const missing = AgentOption(
        key: 'missing',
        label: 'Missing',
        agent: 'missing',
        models: ['Default'],
        efforts: ['Default'],
        defaultModel: 'Default',
        defaultEffort: 'Default',
        connected: false,
        local: false,
      );
      final launchable = launchableAgentOptions([claudeFallback, missing]);
      expect(launchable.map((option) => option.key), ['claude']);
    });
    const hermesFallback = AgentOption(
      key: 'hermes',
      label: 'Hermes',
      agent: 'hermes',
      models: ['Default'],
      efforts: ['Default'],
      defaultModel: 'Default',
      defaultEffort: 'Default',
      connected: true,
      local: false,
    );
    final fallback = [claudeFallback, hermesFallback];

    test(
      'an empty discovery list changes nothing (route failed/returned none)',
      () {
        final merged = mergeAgentOptionsWithFallback([], fallback);
        expect(merged, same(fallback));
      },
    );

    test('a discovered entry replaces its matching fallback key by value', () {
      const discoveredClaude = AgentOption(
        key: 'claude',
        label: 'Claude Code',
        agent: 'claude',
        models: ['nova', 'fable', 'opus', 'sonnet', 'haiku'],
        efforts: ['Ultracode', 'max', 'xhigh', 'high', 'medium', 'low'],
        defaultModel: 'opus',
        defaultEffort: 'high',
        connected: true,
        local: false,
      );
      final merged = mergeAgentOptionsWithFallback([
        discoveredClaude,
      ], fallback);
      expect(merged.length, 2);
      expect(
        merged[0].models,
        contains('nova'),
      ); // newly-discovered model surfaced
      expect(merged[1], same(hermesFallback)); // untouched key kept verbatim
    });

    test(
      'a key discovery is silent about keeps its fallback (never dropped)',
      () {
        const discoveredCodexOnly = AgentOption(
          key: 'codex',
          label: 'Codex',
          agent: 'codex',
          models: ['gpt-5.5'],
          efforts: ['high'],
          defaultModel: 'gpt-5.5',
          defaultEffort: 'high',
          connected: true,
          local: false,
        );
        final merged = mergeAgentOptionsWithFallback([
          discoveredCodexOnly,
        ], fallback);
        // Both original fallback keys survive...
        expect(merged.any((o) => o.key == 'claude'), isTrue);
        expect(merged.any((o) => o.key == 'hermes'), isTrue);
        // ...plus the newly-seen key discovery returned that the fallback
        // list never had.
        expect(merged.any((o) => o.key == 'codex'), isTrue);
        expect(merged.length, 3);
      },
    );

    test(
      'fallback order is preserved; new discovery-only keys append at the end',
      () {
        const discoveredOllama = AgentOption(
          key: 'ollama',
          label: 'Ollama',
          agent: 'local',
          models: ['qwen3:30b'],
          efforts: ['Default'],
          defaultModel: 'qwen3:30b',
          defaultEffort: 'Default',
          connected: true,
          local: true,
        );
        final merged = mergeAgentOptionsWithFallback([
          discoveredOllama,
        ], fallback);
        expect(merged.map((o) => o.key).toList(), [
          'claude',
          'hermes',
          'ollama',
        ]);
      },
    );
  });

  group('estimateTurnCostUsd', () {
    test('local/ollama agents are always free regardless of model', () {
      final estimate = estimateTurnCostUsd(
        agent: 'ollama',
        usage: const TurnUsageSnapshot(
          inputTokens: 999999,
          outputTokens: 999999,
          model: 'opus', // even a "priced" model string must not matter here
        ),
      );
      expect(estimate.kind, CostEstimateKind.freeLocal);
      expect(estimate.usd, 0);
    });

    test('an unrecognized model shows no invented dollar figure', () {
      final estimate = estimateTurnCostUsd(
        agent: 'claude',
        usage: const TurnUsageSnapshot(inputTokens: 1000, outputTokens: 500),
      );
      expect(estimate.kind, CostEstimateKind.unknown);
    });

    test(
      'computes input + discounted cache-read + output at the priced rate',
      () {
        final estimate = estimateTurnCostUsd(
          agent: 'claude',
          usage: const TurnUsageSnapshot(
            inputTokens: 1000,
            cacheReadTokens: 2000,
            outputTokens: 500,
            model: 'claude-opus-4-8',
          ),
        );
        expect(estimate.kind, CostEstimateKind.priced);
        // 1000*(5/1e6) + 2000*(5/1e6*0.1) + 500*(25/1e6) = 0.005 + 0.001 + 0.0125
        expect(estimate.usd, closeTo(0.0185, 1e-9));
      },
    );

    test(
      'haiku is the cheapest tier and fable the most expensive for equal usage',
      () {
        const usage = TurnUsageSnapshot(
          inputTokens: 10000,
          outputTokens: 10000,
        );
        final haiku = estimateTurnCostUsd(
          agent: 'claude',
          usage: usage.copyWith(model: 'haiku'),
        );
        final sonnet = estimateTurnCostUsd(
          agent: 'claude',
          usage: usage.copyWith(model: 'sonnet'),
        );
        final opus = estimateTurnCostUsd(
          agent: 'claude',
          usage: usage.copyWith(model: 'opus'),
        );
        final fable = estimateTurnCostUsd(
          agent: 'claude',
          usage: usage.copyWith(model: 'fable'),
        );
        expect(haiku.usd, lessThan(sonnet.usd));
        expect(sonnet.usd, lessThan(opus.usd));
        expect(opus.usd, lessThan(fable.usd));
      },
    );
  });

  group('formatUsd', () {
    test('zero or negative amounts show as \$0.00', () {
      expect(formatUsd(0), '\$0.00');
      expect(formatUsd(-1.5), '\$0.00');
    });

    test(
      'sub-cent amounts get 4 decimal places so they don\'t read as free',
      () {
        expect(formatUsd(0.0031), '\$0.0031');
        expect(formatUsd(0.0001), '\$0.0001');
      },
    );

    test('a cent or more uses the usual 2 decimal places', () {
      expect(formatUsd(0.02), '\$0.02');
      expect(formatUsd(1.5), '\$1.50');
      expect(formatUsd(12), '\$12.00');
    });
  });

  group('formatCostEstimate', () {
    test(
      'priced -> dollar figure, freeLocal -> "\$0 local", unknown -> null',
      () {
        expect(
          formatCostEstimate(const CostEstimate(CostEstimateKind.priced, 0.02)),
          '\$0.02',
        );
        expect(formatCostEstimate(CostEstimate.freeLocal), '\$0 local');
        expect(formatCostEstimate(CostEstimate.unknown), isNull);
      },
    );
  });

  group('formatUsageStripLine', () {
    test('returns empty string when there is nothing to show', () {
      expect(formatUsageStripLine(usage: null), '');
      expect(formatUsageStripLine(usage: const TurnUsageSnapshot()), '');
    });

    test('assembles every non-zero segment, cache tucked under "In"', () {
      final line = formatUsageStripLine(
        usage: const TurnUsageSnapshot(
          inputTokens: 1200,
          cacheReadTokens: 340,
          outputTokens: 450,
          toolCalls: 3,
        ),
        costLabel: '\$0.0123',
      );
      expect(
        line,
        'In 1.2k (cache 340)  ·  Out 450  ·  Tools 3  ·  Est. \$0.0123',
      );
    });

    test(
      'omits zero/absent segments independently, including cost when null',
      () {
        expect(
          formatUsageStripLine(
            usage: const TurnUsageSnapshot(outputTokens: 450),
          ),
          'Out 450',
        );
        expect(
          formatUsageStripLine(
            usage: const TurnUsageSnapshot(inputTokens: 100, toolCalls: 1),
            costLabel: null,
          ),
          'In 100  ·  Tools 1',
        );
      },
    );

    test('tools segment shows count and token estimate (v4.0.6)', () {
      expect(
        formatUsageStripLine(usage: const TurnUsageSnapshot(toolCalls: 1)),
        'Tools 1',
      );
      expect(
        formatUsageStripLine(
          usage: const TurnUsageSnapshot(toolCalls: 5, toolTokens: 5300),
        ),
        'Tools 5 ~5.3k',
      );
    });
  });
  group('project tree boot ordering (v4.3.4)', () {
    // The file tree needs one thing — the project root — and initState reads
    // it synchronously from the boot file. It was still queued behind
    // /app-state and /projects, two calls it does not depend on, so the pane
    // sat empty for three round trips instead of one.

    test('a restored project root starts the tree straight away', () {
      expect(
        bootProjectTreeRoot(pane: 'project', selectedRoot: '/home/user/proj'),
        '/home/user/proj',
      );
    });

    test('a conversation start fetches no tree', () {
      // Otherwise it puts "Loading project files" on screen for a view the
      // user did not open.
      expect(
        bootProjectTreeRoot(pane: 'conversation', selectedRoot: '/home/user/proj'),
        '',
      );
    });

    test('no restored root means the /projects response decides', () {
      expect(bootProjectTreeRoot(pane: 'project', selectedRoot: ''), '');
      expect(
        shouldStartProjectTreeFromProjects(
          bootRoot: '/home/user/proj',
          pane: 'project',
          alreadyStarted: '',
        ),
        isTrue,
      );
    });

    test('the same root is never started twice', () {
      // Starting it twice re-clears the pane mid-flight — the flash this fix
      // exists to remove.
      expect(
        shouldStartProjectTreeFromProjects(
          bootRoot: '/home/user/proj',
          pane: 'project',
          alreadyStarted: '/home/user/proj',
        ),
        isFalse,
      );
    });

    test('a different root than the one booted is still started', () {
      expect(
        shouldStartProjectTreeFromProjects(
          bootRoot: '/home/user/other',
          pane: 'project',
          alreadyStarted: '/home/user/proj',
        ),
        isTrue,
      );
    });

    test('no project at all starts nothing', () {
      expect(
        shouldStartProjectTreeFromProjects(
          bootRoot: '',
          pane: 'project',
          alreadyStarted: '',
        ),
        isFalse,
      );
      expect(
        shouldStartProjectTreeFromProjects(
          bootRoot: '/home/user/proj',
          pane: 'conversation',
          alreadyStarted: '',
        ),
        isFalse,
      );
    });
  });
  group('live activity in a running turn (v4.3.5)', () {
    // While an agent worked, the chat showed one word — "Working..." — so a
    // turn reading files, running commands and writing images looked frozen
    // for minutes (reported: "I've asked crews to work, I see NO movement").
    // The steps existed the whole time, parked behind the Work Log toggle.

    WorkLogEntry entry(
      String content, {
      String tag = 'tool',
      String file = '',
    }) => WorkLogEntry(
      id: content,
      type: 'system',
      tag: tag,
      filePath: file,
      content: content,
      time: '',
    );

    test('working is not duplicated inside the reply text box', () {
      expect(runningReplyContent(const []), isEmpty);
      expect(runningReplyContent(const ['Reading file']), '  · Reading file');
      expect(
        runningReplyContent(const ['Reading file']),
        isNot(contains('Working')),
      );
    });

    test('shows the most recent steps, newest last', () {
      final lines = liveActivityLines([
        entry('Read'),
        entry('Bash'),
        entry('Edit'),
      ]);
      expect(lines, ['Read', 'Ran a command', 'Changed']);
    });

    test('keeps only the last few when a turn is long', () {
      final lines = liveActivityLines([
        for (var i = 0; i < 30; i++) entry('step $i'),
      ], max: 4);
      expect(lines, ['step 26', 'step 27', 'step 28', 'step 29']);
    });

    test('collapses a run of identical steps', () {
      // Six identical "Read" lines say less than one.
      final lines = liveActivityLines([
        entry('Read'),
        entry('Read'),
        entry('Read'),
        entry('Bash'),
      ]);
      expect(lines, ['Read', 'Ran a command']);
    });

    test('drops blank steps rather than printing empty bullets', () {
      final lines = liveActivityLines([entry('  '), entry(''), entry('Read')]);
      expect(lines, ['Read']);
    });

    test('flattens newlines so one step stays one line', () {
      final lines = liveActivityLines([entry('checking crops\n  for bleed')]);
      expect(lines, ['checking crops for bleed']);
    });

    test('truncates a very long step instead of flooding the card', () {
      final lines = liveActivityLines([entry('x' * 400)]);
      expect(lines.single.length, 110);
      expect(lines.single.endsWith('\u2026'), isTrue);
    });

    test('drops the client\'s own plumbing, keeps the actions', () {
      // A running turn listed a rate-limit JSON blob, tool_progress
      // heartbeats and the agent's own prose beside its real steps
      // (reported: "it shouldn't be showing me all this work log crap").
      final lines = liveActivityLines([
        entry('{"type":"rate_limit_event","status":"allowed"}', tag: 'system'),
        entry('Sure — running it again so the files pop up', tag: 'note'),
        entry('UNSAFE agent permissions override is enabled', tag: 'system'),
        entry('running', tag: 'worker_update'),
        entry('Read', tag: 'tool'),
      ]);
      expect(lines, ['Read']);
    });

    test('a step says what file it touched', () {
      // A bare "Read" said nothing about what the agent was working on.
      final lines = liveActivityLines([
        entry('Read', file: '/home/user/art/ship-concept1.jpeg'),
      ]);
      expect(lines, ['Read ship-concept1.jpeg']);
    });

    test('a JSON blob is dropped even if something tags it as a tool', () {
      final lines = liveActivityLines([
        entry('{"tool_use_id":"abc"}', tag: 'tool'),
        entry('Bash', tag: 'tool'),
      ]);
      expect(lines, ['Ran a command']);
    });

    test('the agent\'s own commands count as steps', () {
      // Tagged commandExecution, not command — the latter is Crews launching
      // the client, which is our plumbing rather than the agent's work.
      final lines = liveActivityLines([
        entry('\$ magick crop', tag: 'commandExecution'),
      ]);
      expect(lines, ['\$ magick crop']);
    });

    test('no work log yet means no bullets, not a crash', () {
      expect(liveActivityLines(const []), isEmpty);
      expect(liveActivityLines([entry('Read')], max: 0), isEmpty);
    });
  });
  group('steps on a finished turn (v4.3.5)', () {
    // A finished turn showed its answer and nothing else, so what the agent
    // actually did was only reachable by finding the Work Log toggle
    // (reported: "even though it did that work....i dont see it").

    WorkLogEntry entry(String id, String content) => WorkLogEntry(
      id: id,
      type: 'system',
      tag: 'tool',
      content: content,
      time: '',
    );

    test('a reply gets its own turn\'s steps, not another turn\'s', () {
      final log = [
        entry('t1-work-0', 'Read A'),
        entry('t2-work-0', 'Read B'),
        entry('t2-work-1', 'Bash'),
      ];
      final steps = turnStepsFor('t2-agent', log);
      expect(steps.map((s) => s.content), ['Read B', 'Bash']);
    });

    test('a user message never shows steps', () {
      final log = [entry('t1-work-0', 'Read A')];
      expect(turnStepsFor('t1-user-0', log), isEmpty);
    });

    test('the newest reply picks up steps that arrived live', () {
      // The app does not refetch when a turn ends, so steps that streamed in
      // still carry their live ids rather than the server's turn-prefixed
      // ones.
      final log = [
        entry('live-work-1712', 'Read'),
        entry('live-work-1713', 'Bash'),
      ];
      expect(turnStepsFor('t9-agent', log, isLatest: true).length, 2);
    });

    test('an older reply does not claim the live steps', () {
      // They belong to the turn that just ran, not to one from an hour ago.
      final log = [entry('live-work-1712', 'Read')];
      expect(turnStepsFor('t1-agent', log, isLatest: false), isEmpty);
    });

    test('a turn with its own steps ignores the live ones', () {
      final log = [entry('t3-work-0', 'Edit'), entry('live-work-9', 'Read')];
      final steps = turnStepsFor('t3-agent', log, isLatest: true);
      expect(steps.map((s) => s.content), ['Edit']);
    });

    test('no steps at all is empty, not a crash', () {
      expect(turnStepsFor('t1-agent', const []), isEmpty);
      expect(turnStepsFor('', const []), isEmpty);
    });
  });
  group('images render instead of hanging (v4.3.5)', () {
    // The live file panels choose what to show from the preview TEXT, and an
    // image has none — the bridge sends empty content for anything that is
    // not text. So an image panel sat on "Loading…" forever, which is what
    // the Art view showed for three finished ship PNGs.

    test('knows the picture formats the bridge serves', () {
      for (final path in const [
        '/a/ship.png',
        '/a/ship.JPG',
        '/a/ship.jpeg',
        '/a/ship.webp',
        '/a/ship.gif',
        '/a/ship.bmp',
        '/a/ship.avif',
        '/a/icon.svg',
      ]) {
        expect(isImagePath(path), isTrue, reason: path);
      }
    });

    test('does not treat code or docs as pictures', () {
      for (final path in const [
        '/a/main.dart',
        '/a/README.md',
        '/a/notes.txt',
        '/a/scene.tscn',
        '/a/pngs.md',
        '/a/jpg',
      ]) {
        expect(isImagePath(path), isFalse, reason: path);
      }
    });
  });
  group('dragging a file out (v4.3.9)', () {
    // A file manager takes a URI and copies the file itself. A web page
    // cannot open a path — an upload box reads the DROPPED BYTES — so a drag
    // carrying only a path arrives as nothing (reported: "it drags but not to
    // meshy.ai... the whole point was to get it over to meshy. or any where").

    test('a picture is offered under its own format', () {
      expect(dragFormatForPath('/a/ship.png'), Formats.png);
      expect(dragFormatForPath('/a/ship.jpg'), Formats.jpeg);
      expect(dragFormatForPath('/a/ship.jpeg'), Formats.jpeg);
      expect(dragFormatForPath('/a/loop.gif'), Formats.gif);
      expect(dragFormatForPath('/a/ship.webp'), Formats.webp);
      expect(dragFormatForPath('/a/ship.bmp'), Formats.bmp);
      expect(dragFormatForPath('/a/icon.svg'), Formats.svg);
    });

    test('case does not matter — cameras write .JPG', () {
      expect(dragFormatForPath('/a/PHOTO.JPG'), Formats.jpeg);
      expect(dragFormatForPath('/a/SHIP.PNG'), Formats.png);
    });

    test('anything else drags as a path only', () {
      // Still draggable to a file manager; there is just no byte format to
      // announce it as.
      expect(dragFormatForPath('/a/main.dart'), isNull);
      expect(dragFormatForPath('/a/README.md'), isNull);
      expect(dragFormatForPath('/a/pngs.md'), isNull);
      expect(dragFormatForPath('/a/noextension'), isNull);
    });
  });
  group('the Art view appears only when there is art (v4.4.0)', () {
    // Requested: "can we make the app smart enough to know if there are
    // images within a project or not? and it ONLY appears if there are... if
    // there are no images it does not appear".

    test('a project with pictures offers it', () {
      expect(
        showArtView(hasImages: true, mode: ProjectFileViewMode.code),
        isTrue,
      );
    });

    test('a project that is pure code does not', () {
      for (final mode in const [
        ProjectFileViewMode.code,
        ProjectFileViewMode.docs,
        ProjectFileViewMode.all,
      ]) {
        expect(
          showArtView(hasImages: false, mode: mode),
          isFalse,
          reason: '$mode',
        );
      }
    });

    test('the view you are standing in never vanishes under you', () {
      // Filtered to Art, then the last picture is deleted: the button has to
      // stay or there is no way back out.
      expect(
        showArtView(hasImages: false, mode: ProjectFileViewMode.images),
        isTrue,
      );
    });
  });

  group('has_images survives the trip from the bridge (v4.4.0)', () {
    test('true when the bridge says so', () {
      final snapshot = ProjectFilesSnapshot.fromJson({
        'root': '/p',
        'entries': [],
        'has_images': true,
      });
      expect(snapshot.hasImages, isTrue);
    });

    test('false when it says so, and when it says nothing', () {
      expect(
        ProjectFilesSnapshot.fromJson({
          'root': '/p',
          'entries': [],
          'has_images': false,
        }).hasImages,
        isFalse,
      );
      expect(
        ProjectFilesSnapshot.fromJson({'root': '/p', 'entries': []}).hasImages,
        isFalse,
      );
    });

    test('an empty snapshot offers no Art button', () {
      expect(ProjectFilesSnapshot.empty().hasImages, isFalse);
    });
  });
  group('steps show the command, not the shell (v4.4.2)', () {
    // Codex runs everything through a login shell, so every step read
    // `$ /bin/bash -lc "..."` — the wrapper, the quoting and the escapes all
    // on screen, with the real command buried (reported: "showing me nonsense
    // instead of meaningful conversation").

    test('unwraps a real Codex step', () {
      expect(
        readableCommand(
          '\$ /bin/bash -lc "magick src-tauri/icons/icon.png -resize 44x44 out.png"',
        ),
        '\$ magick src-tauri/icons/icon.png -resize 44x44 out.png',
      );
    });

    test('puts back the quotes the shell forced out', () {
      expect(
        readableCommand('\$ /bin/bash -lc "node -e \\"console.log(1)\\""'),
        '\$ node -e "console.log(1)"',
      );
    });

    test('a multi-line script shows its first line and says there is more', () {
      final out = readableCommand('\$ /bin/bash -lc "cd app\nnpm run build"');
      expect(out, startsWith(r'$ cd app'));
      expect(out, endsWith('…'));
    });

    test('sh and zsh are unwrapped too', () {
      expect(readableCommand(r'$ sh -c "ls -la"'), r'$ ls -la');
      expect(readableCommand(r'$ /usr/bin/zsh -lc "pwd"'), r'$ pwd');
    });

    test('a plain command is left alone', () {
      expect(
        readableCommand(r'$ codex exec <prompt>'),
        r'$ codex exec <prompt>',
      );
      expect(readableCommand('Read'), 'Read');
      expect(readableCommand('Bash'), 'Bash');
    });

    test('something that only looks like a shell is left alone', () {
      // "bashful" is not bash; the wrapper has to match the whole word.
      expect(readableCommand(r'$ bashful -c hello'), r'$ bashful -c hello');
    });

    test('empty and whitespace do not crash', () {
      expect(readableCommand(''), '');
      expect(readableCommand('   '), '');
    });
  });
  group('quick-swap row lights the right client (v4.4.3)', () {
    // Requested: "add the 4 favorite ai agents to the bottom of the agent chat
    // box for a quick swap... just like they appear on the conversation tab".
    // The lit chip is the client you are actually talking to.

    test('the same client matches', () {
      expect(sameAgent('claude', 'claude'), isTrue);
      expect(sameAgent('codex', 'codex'), isTrue);
    });

    test('ollama and local are the same client', () {
      // A session records "local"; the favourites list calls it "ollama".
      // Without this the lit chip is wrong for every Ollama chat.
      expect(sameAgent('ollama', 'local'), isTrue);
      expect(sameAgent('local', 'ollama'), isTrue);
    });

    test('case and stray spaces do not matter', () {
      expect(sameAgent('Claude', ' claude '), isTrue);
    });

    test('different clients do not match', () {
      expect(sameAgent('claude', 'codex'), isFalse);
      expect(sameAgent('ollama', 'claude'), isFalse);
    });

    test('nothing matches nothing — no chip lights on a blank session', () {
      expect(sameAgent('', ''), isFalse);
      expect(sameAgent('claude', ''), isFalse);
      expect(sameAgent('', 'claude'), isFalse);
    });
  });
  group('swapping client lands on that client\'s chat (v4.4.4)', () {
    // "if you switched clients it would just swap the chat to the next clients
    // chat box" — not a brand-new chat every tap.

    CrewsSession chat(String id, String agent, String updated) =>
        CrewsSession.fromJson({
          'id': id,
          'agent': agent,
          'title': id,
          'project_chat': true,
          'project_root': '/p',
          'cwd': '/p',
          'updated_at': updated,
        });

    final sessions = [
      chat('claude-old', 'claude', '2026-08-01T10:00:00Z'),
      chat('codex-new', 'codex', '2026-08-03T10:00:00Z'),
      chat('codex-old', 'codex', '2026-08-02T10:00:00Z'),
      chat('ollama-one', 'local', '2026-08-01T09:00:00Z'),
    ];

    test('finds the client\'s chat in this project', () {
      expect(projectChatForAgent(sessions, '/p', 'claude')?.id, 'claude-old');
    });

    test('picks the NEWEST when the client has several', () {
      // Otherwise a tap drops you into a chat from a fortnight ago.
      expect(projectChatForAgent(sessions, '/p', 'codex')?.id, 'codex-new');
    });

    test('an Ollama chat is found under either name', () {
      expect(projectChatForAgent(sessions, '/p', 'ollama')?.id, 'ollama-one');
      expect(projectChatForAgent(sessions, '/p', 'local')?.id, 'ollama-one');
    });

    test('no chat with that client means one gets created', () {
      expect(projectChatForAgent(sessions, '/p', 'gemini'), isNull);
    });

    test('another project\'s chats are not borrowed', () {
      expect(projectChatForAgent(sessions, '/other', 'claude'), isNull);
    });

    test('a blank client name finds nothing', () {
      expect(projectChatForAgent(sessions, '/p', ''), isNull);
      expect(projectChatForAgent(const [], '/p', 'claude'), isNull);
    });
  });
  group('changing chat does not disturb the project pane (v4.4.5)', () {
    // "the entire project skips when i click a new client... it should never
    // make the project box skip. just smoothly transition the project chat"

    test('same project — leave the file pane alone', () {
      expect(
        shouldReloadProjectFiles(rootBefore: '/p', rootAfter: '/p'),
        isFalse,
      );
    });

    test('different project — rebuild it', () {
      expect(
        shouldReloadProjectFiles(rootBefore: '/p', rootAfter: '/other'),
        isTrue,
      );
    });

    test('arriving at a project from none — rebuild it', () {
      expect(shouldReloadProjectFiles(rootBefore: '', rootAfter: '/p'), isTrue);
    });

    test('no project to show — nothing to rebuild', () {
      expect(
        shouldReloadProjectFiles(rootBefore: '/p', rootAfter: ''),
        isFalse,
      );
      expect(shouldReloadProjectFiles(rootBefore: '', rootAfter: ''), isFalse);
    });
  });
  group('steps read in plain words (v4.5.0)', () {
    // "I'm glad it's doing it but no one knows what this means" — the steps
    // read "Bash", "Bash icon_head.png", tool names lifted from the client.

    test('a tool name becomes a sentence', () {
      expect(plainStepLine('Bash', ''), 'Ran a command');
      expect(plainStepLine('Grep', ''), 'Searched the files');
      expect(plainStepLine('Task', ''), 'Handed work to a helper');
    });

    test('a file gets joined on naturally', () {
      expect(
        plainStepLine('Bash', 'icon_head.png'),
        'Ran a command on icon_head.png',
      );
      expect(plainStepLine('Read', 'cmp_dark.png'), 'Read cmp_dark.png');
      expect(plainStepLine('Write', 'ship.png'), 'Wrote ship.png');
      expect(plainStepLine('Edit', 'main.dart'), 'Changed main.dart');
    });

    test('an unknown tool keeps its own name rather than a wrong guess', () {
      expect(plainStepLine('SomeNewTool', ''), 'SomeNewTool');
      expect(plainStepLine('SomeNewTool', 'a.png'), 'SomeNewTool a.png');
      expect(plainToolName('SomeNewTool'), isNull);
    });

    test('a real shell command is left as the command', () {
      // Unwrapped commands are the useful thing; do not reword them.
      expect(
        plainStepLine(r'$ magick icon.png -resize 44x44 out.png', ''),
        r'$ magick icon.png -resize 44x44 out.png',
      );
    });
  });

  group("Crews's own launch is not a step (v4.5.0)", () {
    // The steps showed `$ claude -p --output-format stream-json …` — Crews
    // starting the client, not work the agent did (reported: "this is
    // unacceptable").

    WorkLogEntry entry(String tag, String content) => WorkLogEntry(
      id: content,
      type: 'system',
      tag: tag,
      content: content,
      time: '',
    );

    test('the client launch is dropped', () {
      expect(
        isRealStep(
          entry('command', r'$ claude -p --output-format stream-json'),
        ),
        isFalse,
      );
      expect(isRealStep(entry('command', r'$ codex exec <prompt>')), isFalse);
    });

    test("the agent's own commands are kept", () {
      expect(
        isRealStep(
          entry('commandExecution', r'$ magick icon.png -resize 44x44'),
        ),
        isTrue,
      );
    });

    test('tools and file changes are still steps', () {
      expect(isRealStep(entry('tool', 'Read')), isTrue);
      expect(isRealStep(entry('fileChange', 'ship.png')), isTrue);
    });
  });
  group('the agent is told what is on screen (v4.5.3)', () {
    // "I want it to be self aware. if I have a specific tab open in project
    // manager. I want it to know which tab is open so if I say 'see the folder
    // icon in the viewer? it needs to be altered'".

    test('names the project, the open file and the list view', () {
      final line = openViewContextLine(
        projectName: 'Wayfinder',
        projectRoot: '/home/user/wayfinder',
        openFilePath: '/home/user/wayfinder/static/icons/folders.png',
        fileView: ProjectFileViewMode.images,
        showingWorkLog: false,
      );
      expect(line, contains('Wayfinder'));
      expect(line, contains('static/icons/folders.png'));
      expect(line, contains('images'));
    });

    test('the open file is shown relative to the project, not absolute', () {
      final line = openViewContextLine(
        projectName: 'Wayfinder',
        projectRoot: '/home/user/wayfinder',
        openFilePath: '/home/user/wayfinder/a/b.png',
        fileView: ProjectFileViewMode.all,
        showingWorkLog: false,
      );
      expect(line, contains('a/b.png'));
      expect(line, isNot(contains('/home/user/wayfinder/a/b.png')));
    });

    test('nothing open means nothing sent', () {
      // It rides on every message, so it has to earn its place.
      expect(
        openViewContextLine(
          projectName: '',
          projectRoot: '',
          openFilePath: '',
          fileView: ProjectFileViewMode.code,
          showingWorkLog: false,
        ),
        isEmpty,
      );
    });

    test('a project with no file open still says which project', () {
      final line = openViewContextLine(
        projectName: 'Wayfinder',
        projectRoot: '/home/user/wayfinder',
        openFilePath: '',
        fileView: ProjectFileViewMode.code,
        showingWorkLog: false,
      );
      expect(line, contains('Wayfinder'));
      expect(line, isNot(contains('viewer right now')));
    });

    test('it stays one short note, not a preamble', () {
      final line = openViewContextLine(
        projectName: 'Wayfinder',
        projectRoot: '/home/user/wayfinder',
        openFilePath: '/home/user/wayfinder/static/icons/folders.png',
        fileView: ProjectFileViewMode.images,
        showingWorkLog: true,
      );
      expect(line.split('\n').length, lessThan(7));
      expect(line.split(' ').length, lessThan(60));
    });

    test('the agent is told not to parrot it back', () {
      final line = openViewContextLine(
        projectName: 'W',
        projectRoot: '/w',
        openFilePath: '',
        fileView: ProjectFileViewMode.code,
        showingWorkLog: false,
      );
      expect(line, contains('do not mention this note'));
    });
  });
  group('Run Tests result fits the status line (v4.5.6)', () {
    // A test run's real output is hundreds of lines; the status bar has room
    // for one. Pass or fail first, because that is the whole question.

    test('a passing run says so, with the counts', () {
      final line = projectTaskSummaryLine('test', {
        'passed': true,
        'summary': ['---------', 'Ran 213 tests in 12.208s', 'OK'],
      });
      expect(line, contains('passed'));
      expect(line, contains('213'));
    });

    test('a failing run says FAILED, not something softer', () {
      final line = projectTaskSummaryLine('test', {
        'passed': false,
        'summary': ['Ran 213 tests in 12.208s', 'FAILED (failures=2)'],
      });
      expect(line, contains('FAILED'));
    });

    test('a project it cannot run reports why', () {
      final line = projectTaskSummaryLine('test', {
        'error': 'no recognised project here',
      });
      expect(line, contains('no recognised project here'));
    });

    test('no counts still gives a verdict', () {
      expect(
        projectTaskSummaryLine('build', {
          'passed': true,
          'summary': <String>[],
        }),
        'build passed',
      );
      expect(projectTaskSummaryLine('build', {'passed': true}), 'build passed');
    });

    test('a long line from the runner is not dragged in', () {
      // The status bar cannot show a 200-character path.
      final line = projectTaskSummaryLine('test', {
        'passed': true,
        'summary': ['x' * 200 + ' 9 things', 'Ran 4 tests'],
      });
      expect(line, 'test passed - Ran 4 tests');
    });
  });
  group('MCP tool names are said in plain words (v4.5.7)', () {
    // "mcp__crews-batch__strip_halo" is the wiring showing through.

    test("Crews's own batch tools get a sentence", () {
      expect(
        plainStepLine('mcp__crews-batch__strip_halo', ''),
        'Cleaned the shadow off images',
      );
      expect(
        plainStepLine('mcp__crews-batch__run_task', ''),
        "Ran the project's tests",
      );
      expect(
        plainStepLine('mcp__crews-batch__batch_replace', ''),
        'Changed text across files',
      );
    });

    test('a tool from someone else at least loses the wiring', () {
      expect(plainStepLine('mcp__supabase__list_tables', ''), 'list tables');
      expect(plainStepLine('mcp__godot__run_project', ''), 'run project');
    });

    test('a file still gets joined on', () {
      expect(
        plainStepLine('mcp__crews-batch__strip_halo', 'folders.png'),
        'Cleaned the shadow off images on folders.png',
      );
    });

    test('ordinary tools are unaffected', () {
      expect(plainStepLine('Read', 'a.png'), 'Read a.png');
      expect(plainStepLine('Bash', ''), 'Ran a command');
    });
  });
  group('a command step says what it ran (v4.6.2)', () {
    // "Ran a command" after ninety seconds tells you nothing about what is
    // taking so long.

    WorkLogEntry step({
      String content = 'Bash',
      String command = '',
      String file = '',
    }) => WorkLogEntry(
      id: 'x',
      type: 'system',
      tag: 'tool',
      content: content,
      command: command,
      filePath: file,
      time: '',
    );

    test('the command wins over the tool name', () {
      expect(
        step(command: 'magick icon.png -resize 44x44 out.png').stepLabel,
        'magick icon.png -resize 44x44 out.png',
      );
    });

    test('a wrapped command is still unwrapped', () {
      expect(
        step(command: r'/bin/bash -lc "npm run build"').stepLabel,
        'npm run build',
      );
    });

    test('no command falls back to plain words', () {
      expect(step().stepLabel, 'Ran a command');
      expect(
        step(content: 'Read', file: '/a/ship.png').stepLabel,
        'Read ship.png',
      );
    });

    test('a very long command is cut, not allowed to flood the card', () {
      final label = step(command: 'magick ${'x' * 400}').stepLabel;
      expect(label.length, 110);
      expect(label.endsWith('…'), isTrue);
    });
  });
  group('a cut-off turn is not called Done (v4.6.3)', () {
    // The stream ended and the backend never said the turn was done — which
    // is what happens when the bridge dies mid-turn. Defaulting to
    // "completed" put a green Done on a turn that wrote 15,507 tokens and no
    // reply (reported: "this is a problem fable just says Done").

    test('no done event means interrupted, not completed', () {
      expect(turnTerminalStatus(null, sawDone: false), 'interrupted');
    });

    test('a normal end is still completed', () {
      expect(turnTerminalStatus(null, sawDone: true), 'completed');
      expect(turnTerminalStatus('completed'), 'completed');
    });

    test('a stop the user asked for is still cancelled', () {
      expect(
        turnTerminalStatus(null, stopRequested: true, sawDone: false),
        'cancelled',
      );
    });

    test("the backend's own word always wins", () {
      expect(turnTerminalStatus('error', sawDone: false), 'error');
      expect(turnTerminalStatus('interrupted', sawDone: true), 'interrupted');
    });

    test('interrupted reads as Cancelled on the bubble, never Done', () {
      final msg = CrewsMessage.fromJson({
        'id': 't-agent',
        'role': 'assistant',
        'content': '',
        'status': 'interrupted',
      });
      expect(msg.statusLabel, 'Cancelled');
      expect(msg.statusLabel, isNot('Done'));
    });
  });

  group('a message shows what was sent with it', () {
    // The bridge always reported these on user messages; the app parsed every
    // other field on the payload and dropped this one, so a picture sent with
    // no words left an empty bubble and one sent with words looked like the
    // picture never went (requested: "after sending an image to Crews it needs
    // to show that I sent the image, even if it just says image").
    test('attachments come off the payload', () {
      final message = CrewsMessage.fromJson({
        'id': 'm1',
        'role': 'user',
        'content': 'look at this',
        'attachments': [
          {'name': 'shot.png', 'path': '/tmp/shot.png', 'is_image': true},
        ],
      });
      expect(message.attachments.length, 1);
      expect(message.attachments.first.label, 'shot.png');
      expect(message.attachments.first.isImage, isTrue);
    });

    test('an image with no words is still visible as an attachment', () {
      final message = CrewsMessage.fromJson({
        'id': 'm2',
        'role': 'user',
        'content': '',
        'attachments': [
          {'name': '', 'path': '/tmp/a/b/clip.mp4', 'is_video': true},
        ],
      });
      expect(message.content, isEmpty);
      expect(message.attachments.single.label, 'clip.mp4');
      expect(message.attachments.single.isVideo, isTrue);
    });

    test('a nameless pathless entry is dropped, not shown as blank', () {
      expect(
        messageAttachmentsFromJson([
          {'name': '', 'path': ''},
          'not a map',
          {'name': 'keep.txt', 'path': ''},
        ]).map((a) => a.label),
        ['keep.txt'],
      );
      expect(messageAttachmentsFromJson(null), isEmpty);
      expect(messageAttachmentsFromJson('nope'), isEmpty);
    });

    test('the kind is inferred from the name when the flag is missing', () {
      final images = messageAttachmentsFromJson([
        {'name': 'a.PNG', 'path': '/tmp/a.PNG'},
      ]);
      expect(images.single.isImage, isTrue);
      expect(isVideoPath('/tmp/x.MOV'), isTrue);
      expect(isVideoPath('/tmp/x.png'), isFalse);
    });

    test('a message with no attachments keeps an empty list, never null', () {
      final message = CrewsMessage.fromJson({
        'id': 'm3',
        'role': 'assistant',
        'content': 'hi',
      });
      expect(message.attachments, isEmpty);
    });
  });

  group('answering a question the running turn asked', () {
    test('a plain yes/no question is offered as buttons', () {
      expect(
        questionInReply(
          'Linux is rebuilt.\n\nShould I restart your chat server?',
        ),
        'Should I restart your chat server?',
      );
      expect(
        questionInReply('**What I need from you:** yes or no on this?'),
        contains('yes or no'),
      );
      expect(
        questionInReply('- Do you want me to launch the AppImage?'),
        'Do you want me to launch the AppImage?',
      );
    });

    test('an OPEN question gets no buttons', () {
      // Two buttons under a question they cannot answer is worse than none.
      expect(questionInReply('What should I call it?'), '');
      expect(questionInReply('Which project did you mean?'), '');
      expect(questionInReply('How do you want this laid out?'), '');
    });

    test('a reply that is not asking anything gets no buttons', () {
      expect(questionInReply('Linux is rebuilt and installed.'), '');
      expect(questionInReply(''), '');
      expect(questionInReply('   \n  \n '), '');
    });

    test('only the LAST line counts', () {
      // An earlier question already answered must not re-arm the buttons.
      expect(questionInReply('Should I do it?\n\nDone - it is installed.'), '');
    });

    test('a rambling paragraph ending in ? is not a button prompt', () {
      expect(questionInReply('${'x' * 300}?'), '');
    });
  });

  group('a turn that answers nothing is sent again', () {
    // The real case: a bridge restart killed a background `gh run watch`, and
    // the very next turn spent itself on "no completion record was found for
    // this background shell command" and ended without answering the message
    // typed that minute. In a terminal it would still be there to answer.
    test('a clean finish with no reply is resent once', () {
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: '',
          prompt: 'zipping works but I do not like where the toast is',
          alreadyResent: false,
          stopRequested: false,
        ),
        isTrue,
      );
    });

    test('never twice - a second empty reply is left alone', () {
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: '',
          prompt: 'anything',
          alreadyResent: true,
          stopRequested: false,
        ),
        isFalse,
      );
    });

    test('a turn that actually answered is never resent', () {
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: 'Done - it is installed.',
          prompt: 'anything',
          alreadyResent: false,
          stopRequested: false,
        ),
        isFalse,
      );
    });

    test('a stop or an error is the owner/the world, not a swallow', () {
      for (final status in const ['interrupted', 'error', 'cancelled', '']) {
        expect(
          shouldAutoResendEmptyReply(
            status: status,
            replyText: '',
            prompt: 'anything',
            alreadyResent: false,
            stopRequested: false,
          ),
          isFalse,
          reason: status,
        );
      }
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: '',
          prompt: 'anything',
          alreadyResent: false,
          stopRequested: true,
        ),
        isFalse,
      );
    });

    test('an empty prompt has nothing to resend', () {
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: '',
          prompt: '   ',
          alreadyResent: false,
          stopRequested: false,
        ),
        isFalse,
      );
    });
  });

  group('cross-project guard', () {
    final projects = [
      CrewsProject.fromJson({
        'name': 'The Bean Farm',
        'root': '/w/projects/Open Projects/The Bean Farm',
      }),
      CrewsProject.fromJson({
        'name': 'Adcap Meter',
        'root': '/w/projects/Open Games/adcap-meter',
      }),
    ];
    const home = '/w/projects/Scratch/fedora-auto-clicker';

    test('catches another project named in the message', () {
      expect(
        crossProjectMention(
          text: 'make the adcap meter bar narrower',
          currentRoot: home,
          projects: projects,
        ),
        'Adcap Meter',
      );
    });

    test('catches another project by its path', () {
      expect(
        crossProjectMention(
          text: 'edit /w/projects/Open Projects/The Bean Farm/backend',
          currentRoot: home,
          projects: projects,
        ),
        'The Bean Farm',
      );
    });

    test('stays quiet for a message about this project', () {
      expect(
        crossProjectMention(
          text: 'back to the auto clicker, fix the right click chord',
          currentRoot: home,
          projects: projects,
        ),
        '',
      );
    });

    test('does not fire on a name embedded in a longer word', () {
      expect(
        crossProjectMention(
          text: 'the adcap-metering code is unrelated',
          currentRoot: home,
          projects: projects,
        ),
        '',
      );
    });

    test('a twin folder sharing this chat\'s name never raises a warning', () {
      // Two registered folders can carry the same name — the repo and its
      // private notes folder are both "Crews". Naming the
      // project you are already in is not something the owner can act on.
      final twins = [
        CrewsProject.fromJson({
          'name': 'Crews',
          'root': '/w/projects/Open Projects/Crews',
        }),
        CrewsProject.fromJson({
          'name': 'Crews',
          'root': '/w/Crews-private-notes',
        }),
      ];
      expect(
        crossProjectMention(
          text: 'the Crews native composer needs a smaller status',
          currentRoot: '/w/projects/Open Projects/Crews',
          projects: twins,
        ),
        '',
      );
    });

    test('a genuinely different project is still caught beside a twin', () {
      final twins = [
        CrewsProject.fromJson({
          'name': 'Crews',
          'root': '/w/projects/Open Projects/Crews',
        }),
        CrewsProject.fromJson({
          'name': 'Crews',
          'root': '/w/Crews-private-notes',
        }),
        CrewsProject.fromJson({
          'name': 'Adcap Meter',
          'root': '/w/projects/Open Games/adcap-meter',
        }),
      ];
      expect(
        crossProjectMention(
          text: 'make the adcap meter bar narrower',
          currentRoot: '/w/projects/Open Projects/Crews',
          projects: twins,
        ),
        'Adcap Meter',
      );
    });
  });

  group('which project does this message belong to', () {
    CrewsProject proj(String name, String root, Map<String, double> vocab) =>
        CrewsProject.fromJson({'name': name, 'root': root, 'vocabulary': vocab});
    // Weights of the shape the bridge produces: rare words score high.
    final projects = [
      proj('Fedora Auto Clicker', '/p/fedora-auto-clicker', {
        'clicker': 3.1,
        'chord': 2.9,
        'pointer': 2.4,
        'ydotool': 3.0,
        'button': 1.2,
        'adjust': 0.4,
      }),
      proj('Adcap Meter', '/p/adcap-meter', {
        'meter': 3.2,
        'adcap': 3.4,
        'dollar': 2.6,
        'truncate': 2.2,
        'capitalist': 3.0,
        'number': 1.1,
      }),
    ];
    const home = '/p/fedora-auto-clicker';

    test("routes a message that names no project at all", () {
      // The reported case, verbatim.
      expect(
        betterProjectForMessage(
          text:
              'the number meter is too long and we need to adjust it so '
              'that it truncates the dollar amount',
          currentRoot: home,
          projects: projects,
        ),
        'Adcap Meter',
      );
    });

    test('stays silent when the message belongs to this project', () {
      expect(
        betterProjectForMessage(
          text: "the right click chord isn't registering, fix the pointer",
          currentRoot: home,
          projects: projects,
        ),
        '',
      );
    });

    test('stays silent when nothing distinctive was said', () {
      expect(
        betterProjectForMessage(
          text: 'make it bigger',
          currentRoot: home,
          projects: projects,
        ),
        '',
      );
    });

    test('a single faint word is not enough to interrupt', () {
      expect(
        betterProjectForMessage(
          text: 'adjust the number',
          currentRoot: home,
          projects: projects,
        ),
        '',
      );
    });

    test('one project-specific word is enough on its own', () {
      // Reported: "what were my profits in adcap?" typed into the Auto
      // Clicker chat. "adcap" was the only match, and the two-word rule
      // suppressed the warning.
      expect(
        betterProjectForMessage(
          text: 'what were my profits in adcap?',
          currentRoot: home,
          projects: projects,
        ),
        'Adcap Meter',
      );
    });

    test('a rare word that TWO projects share is not decisive alone', () {
      // Measured on the real project list, 31 terms score 3.0+ in two or more
      // vocabularies — flutter, bridge, composer, effort, pane, market. Each
      // was skipping the two-word rule and interrupting on its own (reported:
      // "it regularly tells me I'm sending the wrong chat to the wrong
      // project and it's not correct"). Weight measures rarity across the
      // corpus, so it cannot stand in for belonging to one project.
      final shared = [
        proj('Fedora Auto Clicker', '/p/fedora-auto-clicker', {
          'flutter': 3.4,
          'chord': 2.9,
        }),
        proj('Adcap Meter', '/p/adcap-meter', {'flutter': 3.6, 'meter': 3.2}),
      ];
      expect(
        betterProjectForMessage(
          text: 'the flutter build takes too long',
          currentRoot: '/p/fedora-auto-clicker',
          projects: shared,
        ),
        '',
      );
    });

    test('a rare word only ONE project has still fires alone', () {
      // The case the one-word rule was added for, kept intact: "adcap" sits
      // in Adcap Meter's vocabulary and nowhere else.
      expect(
        betterProjectForMessage(
          text: 'what were my profits in adcap?',
          currentRoot: home,
          projects: projects,
        ),
        'Adcap Meter',
      );
    });

    test('terms split on camelCase and separators alike', () {
      expect(
        messageTerms('fix dollarAmount in adcap-meter'),
        containsAll(<String>['dollar', 'amount', 'adcap', 'meter']),
      );
    });
  });

  // The burning bottom edge (v4.6.5, requested: "a glowing burning
  // emanating light as if it's being consumed by fire... ONLY when it's
  // scrolled down into it. never up and never static").
  group('sampled running-chat pulse', () {
    test('keeps the same smooth breathing shape without a frame ticker', () {
      expect(tabStatusPulseValue(0), closeTo(0, 0.0001));
      expect(tabStatusPulseValue(5), closeTo(0.5, 0.0001));
      expect(tabStatusPulseValue(10), closeTo(1, 0.0001));
      expect(tabStatusPulseValue(15), closeTo(0.5, 0.0001));
      expect(tabStatusPulseValue(20), closeTo(0, 0.0001));
    });

    test('every sampled frame stays inside the valid opacity range', () {
      for (var step = 0; step < tabStatusPulseSteps; step++) {
        expect(tabStatusPulseValue(step), inInclusiveRange(0, 1));
      }
    });
  });

  group('ember edge', () {
    test('content sinking beneath the bottom border feeds the fire', () {
      // A normal list's pixels DECREASE as content slides down and out
      // under the bottom edge — that is the direction that burns.
      expect(emberMotionForDelta(-12), EmberMotion.feed);
      expect(emberMotionForDelta(-0.6), EmberMotion.feed);
    });

    test('content moving away from the border puts the fire out', () {
      expect(emberMotionForDelta(12), EmberMotion.quench);
      expect(emberMotionForDelta(0.6), EmberMotion.quench);
    });

    test('revealing a file names every folder that must open', () {
      expect(ancestorDirsFor('src/fedora_auto_clicker/app.py'), {
        'src',
        'src/fedora_auto_clicker',
      });
      expect(ancestorDirsFor('README.md'), isEmpty);
      expect(ancestorDirsFor('a/b/c/d.txt'), {'a', 'a/b', 'a/b/c'});
    });

    test('a resting view never burns', () {
      expect(emberMotionForDelta(0), EmberMotion.ignore);
      expect(emberMotionForDelta(0.4), EmberMotion.ignore);
      expect(emberMotionForDelta(-0.4), EmberMotion.ignore);
    });
  });

  group('point at the change', () {
    test('an edit in the middle names that line', () {
      expect(firstChangedLine('a\nb\nc', 'a\nB\nc'), 1);
    });

    test('an identical file has nothing to point at', () {
      expect(firstChangedLine('a\nb', 'a\nb'), -1);
    });

    test('text appended to the end points at the first new line', () {
      // Appending must still scroll, not report "no change".
      expect(firstChangedLine('a\nb', 'a\nb\nc\nd'), 2);
    });

    test('a shortened file points at what is left', () {
      expect(firstChangedLine('a\nb\nc\nd', 'a\nb'), 1);
    });

    test('a change on the very first line is found', () {
      expect(firstChangedLine('a\nb', 'z\nb'), 0);
    });

    test('a file written from empty points at the top', () {
      expect(firstChangedLine('', 'hello\nworld'), 0);
    });
  });

  group('which model answered', () {
    test('a bare name passes through', () {
      expect(shortModelLabel('opus'), 'opus');
      expect(shortModelLabel('fable'), 'fable');
    });

    test('the shared claude prefix and the date are dropped', () {
      expect(shortModelLabel('claude-opus-4-5-20260514'), 'opus-4-5');
      expect(shortModelLabel('claude-haiku-4-5-20251001'), 'haiku-4-5');
    });

    test('a vendor prefix is dropped', () {
      expect(shortModelLabel('anthropic/claude-sonnet-4-5'), 'sonnet-4-5');
    });

    test('two different models NEVER render the same', () {
      // The first version collapsed both of these to "gpt 5.6", which destroys
      // the only thing this label is for. These are real values from the
      // owner's own Codex sessions.
      expect(
        shortModelLabel('gpt-5.6-sol'),
        isNot(shortModelLabel('gpt-5.6-terra')),
      );
      expect(
        shortModelLabel('qwen3:8b'),
        isNot(shortModelLabel('qwen3:30b-a3b')),
      );
      expect(
        shortModelLabel('claude-opus-4-5'),
        isNot(shortModelLabel('claude-haiku-4-5')),
      );
    });

    test('a model size is never thrown away', () {
      // "qwen 3" would hide whether it was the 8b or the 30b.
      expect(shortModelLabel('qwen3:30b-a3b'), contains('30b'));
    });

    test('unknown means show nothing, not an empty gap', () {
      expect(shortModelLabel(''), '');
      expect(shortModelLabel('   '), '');
      expect(shortModelLabel('Default'), '');
    });

    test('a model we do not recognise is still shown', () {
      expect(shortModelLabel('mistral-large'), 'mistral-large');
    });
  });

  group('surge border', () {
    test('a document that changed lights up', () {
      expect(
        surgeShouldStart(from: 'abc:120', to: 'abc:186', running: false),
        isTrue,
      );
    });

    test('an untouched document stays dark', () {
      expect(
        surgeShouldStart(from: 'abc:120', to: 'abc:120', running: false),
        isFalse,
      );
    });

    test('a change mid-surge does not restart the light', () {
      // A streaming write changes the content several times a second; the
      // light has to finish its lap instead of snapping back to the corner.
      expect(
        surgeShouldStart(from: 'abc:120', to: 'abc:186', running: true),
        isFalse,
      );
    });

    test('opening a file for the first time does not count as a change', () {
      // Both sides null is what a freshly built panel looks like.
      expect(surgeShouldStart(from: null, to: null, running: false), isFalse);
    });
  });

  group('project chat divider', () {
    test('stays on the real seam with a chat on the left', () {
      expect(projectChatDividerAlignment('left'), Alignment.center);
    });

    test('stays on the real seam with a chat on the right', () {
      expect(projectChatDividerAlignment('right'), Alignment.center);
    });
  });

  // ---- The shipped commands ----------------------------------------------
  //
  // Asked for as buttons, then moved into the command palette: the palette is
  // already the one place commands live, and a second command surface is the
  // duplication the standard forbids.
  //
  // The rule that matters is which commands send straight away and which wait
  // for a subject. Sending "respect " on its own asks for a look at nothing,
  // which is worse than having no command.

  test('the standard is reachable from the palette', () {
    final ids = kAgentCommands.map((c) => c.id).toSet();
    expect(ids, containsAll(['pqpw-lite', 'pqpw-full', 'pqpw-area']));
  });

  test('a request that is complete on its own sends immediately', () {
    for (final id in ['pqpw-lite', 'pqpw-full']) {
      final command = kAgentCommands.firstWhere((c) => c.id == id);
      expect(command.kind, CommandKind.prompt);
      expect(command.sendsImmediately, isTrue, reason: id);
      expect(command.promptText.trim(), command.promptText, reason: id);
    }
  });

  test('a request needing a subject waits, with the cursor after a space', () {
    for (final id in ['pqpw-area', 'respect', 'log-note']) {
      final command = kAgentCommands.firstWhere((c) => c.id == id);
      expect(
        command.sendsImmediately,
        isFalse,
        reason: '$id must not send half a request',
      );
      expect(
        command.promptText.endsWith(' '),
        isTrue,
        reason: '$id must leave room to type the subject',
      );
    }
  });

  test('every prompt command explains itself in plain words', () {
    final prompts = kAgentCommands.where((c) => c.kind == CommandKind.prompt);
    expect(prompts, isNotEmpty);
    for (final command in prompts) {
      expect(command.promptText.trim(), isNotEmpty, reason: command.id);
      expect(command.description.length, greaterThan(30), reason: command.id);
    }
  });

  test('every command promises, in words, that it changes nothing', () {
    // The earlier version of this test banned the word "fix", which is a proxy
    // and a bad one: "you get a list and pick what to fix" is accurate and was
    // rejected. What actually matters is that the promise IS made, so assert
    // the promise rather than the absence of a word.
    final reporting = kAgentCommands.where(
      (c) => c.id.startsWith('pqpw') || c.id == 'respect',
    );
    expect(reporting, isNotEmpty);
    for (final command in reporting) {
      expect(
        command.description.toLowerCase(),
        contains('nothing is changed'),
        reason: '${command.id} must say plainly that it changes nothing',
      );
    }
  });

  // ---- The plan, in words a person can read --------------------------------
  //
  // The agent writes a running plan and rewrites it as work moves; Crews threw
  // the contents away and showed "Updated its plan". The label below is what
  // now appears where he is already looking.

  test('a plan in progress names the step being worked on', () {
    final label = planProgressLabel(const [
      PlanStep(text: 'Read the failing test', state: 'done'),
      PlanStep(text: 'Find the cause', state: 'doing'),
      PlanStep(text: 'Write the fix', state: 'todo'),
    ]);
    expect(label, 'Step 2 of 3: Find the cause');
  });

  test('a finished plan says so plainly', () {
    final label = planProgressLabel(const [
      PlanStep(text: 'One', state: 'done'),
      PlanStep(text: 'Two', state: 'done'),
    ]);
    expect(label, 'All 2 done');
  });

  test('a plan between steps still gives a count, never a blank', () {
    final label = planProgressLabel(const [
      PlanStep(text: 'One', state: 'done'),
      PlanStep(text: 'Two', state: 'todo'),
    ]);
    expect(label, '1 of 2 done');
  });

  test('no plan says nothing at all rather than something empty', () {
    expect(planProgressLabel(const []), isEmpty);
  });

  test('the three states read as plain words', () {
    const done = PlanStep(text: 'x', state: 'done');
    const doing = PlanStep(text: 'x', state: 'doing');
    const todo = PlanStep(text: 'x', state: 'todo');
    expect(done.isDone, isTrue);
    expect(doing.isDoing, isTrue);
    expect(todo.isDone, isFalse);
    expect(todo.isDoing, isFalse);
  });

  // ---- The empty-reply resend must never jump the queue -------------------
  //
  // A turn that ends with nothing written gets sent once more, so a swallowed
  // message is not silently lost. Twice that helped. Once it did this: an old
  // "are you frozen?" went out on its own, and the request he had just written
  // sat in the queue behind it, so the agent worked on the wrong thing.
  // Reported: "some how this are you frozen quesiton from before got
  // recommited and our new questioned got queue".

  test('an empty reply is still resent when nothing else is waiting', () {
    expect(
      shouldAutoResendEmptyReply(
        status: 'completed',
        replyText: '',
        prompt: 'fix the send button',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(seconds: 20),
      ),
      isTrue,
    );
  });

  test('a queued message wins: the old one is NOT resent', () {
    expect(
      shouldAutoResendEmptyReply(
        status: 'completed',
        replyText: '',
        prompt: 'are you frozen?',
        alreadyResent: false,
        stopRequested: false,
        queuedPromptCount: 1,
        turnAge: const Duration(seconds: 20),
      ),
      isFalse,
      reason: 'a newer instruction must not be pushed behind an older one',
    );
  });

  test('a turn he stopped waiting on long ago is not resent', () {
    expect(
      shouldAutoResendEmptyReply(
        status: 'completed',
        replyText: '',
        prompt: 'are you frozen?',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(hours: 2),
      ),
      isFalse,
    );
  });

  test('a fresh turn is still inside the window', () {
    expect(
      shouldAutoResendEmptyReply(
        status: 'completed',
        replyText: '',
        prompt: 'do the thing',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(minutes: 2),
      ),
      isTrue,
    );
  });

  test('the old guards still hold', () {
    // Already resent once, stopped on purpose, a real reply, or no prompt.
    for (final args in [
      {'alreadyResent': true},
      {'stopRequested': true},
    ]) {
      expect(
        shouldAutoResendEmptyReply(
          status: 'completed',
          replyText: '',
          prompt: 'x',
          alreadyResent: args['alreadyResent'] ?? false,
          stopRequested: args['stopRequested'] ?? false,
          turnAge: const Duration(seconds: 5),
        ),
        isFalse,
      );
    }
    expect(
      shouldAutoResendEmptyReply(
        status: 'completed',
        replyText: 'a real answer',
        prompt: 'x',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(seconds: 5),
      ),
      isFalse,
    );
  });

  // ---- A message that got no reply: send, ask, or ignore -------------------
  //
  // His design, after a days-old "are you frozen?" fired on its own and pushed
  // the request he had just written out of the way: "if thats app is
  // disconnected days later we can't just fire off teh question... come up with
  // an alert on that conversation that shows the old questions and asks if we
  // still want to send it".

  test('fresh and alone: sent again straight away', () {
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: '',
        prompt: 'fix the send button',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(seconds: 30),
      ),
      'resend',
    );
  });

  test('days later: he is asked, never fired blind', () {
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: '',
        prompt: 'are you frozen?',
        alreadyResent: false,
        stopRequested: false,
        turnAge: const Duration(days: 3),
      ),
      'ask',
    );
  });

  test('something newer is waiting: he is asked, and it never jumps ahead', () {
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: '',
        prompt: 'are you frozen?',
        alreadyResent: false,
        stopRequested: false,
        queuedPromptCount: 1,
        turnAge: const Duration(seconds: 10),
      ),
      'ask',
    );
  });

  test('a stale message is never silently dropped', () {
    // The one answer that must never happen for a real unanswered message.
    for (final age in [Duration(minutes: 10), Duration(days: 9)]) {
      expect(
        emptyReplyAction(
          status: 'completed',
          replyText: '',
          prompt: 'something he asked',
          alreadyResent: false,
          stopRequested: false,
          turnAge: age,
        ),
        isNot('ignore'),
      );
    }
  });

  test('a real reply, a stop, or a second try: nothing happens', () {
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: 'here is your answer',
        prompt: 'x',
        alreadyResent: false,
        stopRequested: false,
      ),
      'ignore',
    );
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: '',
        prompt: 'x',
        alreadyResent: false,
        stopRequested: true,
      ),
      'ignore',
    );
    expect(
      emptyReplyAction(
        status: 'completed',
        replyText: '',
        prompt: 'x',
        alreadyResent: true,
        stopRequested: false,
      ),
      'ignore',
    );
  });

  // ---- A panel must never wait for something that cannot arrive -----------
  //
  // Three panels sat on "Loading…" for ever. One was a path on the Windows
  // build machine; two were fragments of Rust type text that were never file
  // names. Reported: "whats this? lading queue? ... inestigate the hang on
  // loading".

  test('a windows path says it is on the other machine', () {
    expect(
      previewUnavailableReason(r'C:\gst-install.log'),
      'That file is on the Windows machine, not this one',
    );
    expect(
      previewUnavailableReason(r'D:/builds/out.txt'),
      contains('Windows machine'),
    );
  });

  test('a fragment of code is not a file name', () {
    for (final junk in [
      'Result<CapturedFrame,',
      'Result<Vec<u8>,',
      'Map<String, int>',
    ]) {
      expect(previewUnavailableReason(junk), 'Not a file name', reason: junk);
    }
  });

  test('a bare word with no path and no extension is not a file name', () {
    expect(previewUnavailableReason('ensure_init'), 'Not a file name');
  });

  test('a real local path is left alone to load', () {
    for (final good in [
      '/home/example/Projects/thing.dart',
      'lib/main.dart',
      'notes.md',
    ]) {
      expect(previewUnavailableReason(good), isEmpty, reason: good);
    }
  });

  test('nothing chosen says so, rather than pretending to load', () {
    expect(previewUnavailableReason(''), 'No file chosen');
    expect(previewUnavailableReason('   '), 'No file chosen');
  });
}

CrewsSession _session(
  String id,
  String title,
  String updatedAt, {
  String workerJobId = '',
  String origin = 'local',
  bool userImported = false,
  String cwd = '/tmp/project',
  String projectRoot = '',
  bool projectChat = false,
  String projectId = '',
}) {
  return CrewsSession.fromJson({
    'id': id,
    'title': title,
    'agent': 'claude',
    'origin': origin,
    'cwd': cwd,
    'project_root': projectRoot,
    'updated_at': updatedAt,
    'worker_job_id': workerJobId,
    'user_imported': userImported,
    'project_chat': projectChat,
    'project_id': projectId,
  });
}

// The folder-plus button used to open a single dialog that did both jobs at
// once, so it read as "register a folder I already have" and the make-a-new-one
// half was invisible. Reported: "It looks currently like I can only open one."
// Both doors must be offered, and each must return its own answer.
Future<String?> _pumpChooser(WidgetTester tester, String tapLabel) async {
  String? answer;
  var done = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              answer = await chooseProjectAction(context);
              done = true;
            },
            child: const Text('go'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
  if (tapLabel.isEmpty) return null;
  await tester.tap(find.text(tapLabel));
  await tester.pumpAndSettle();
  expect(done, isTrue, reason: 'the chooser never returned');
  return answer;
}

void _chooserTests() {
  testWidgets('the chooser offers both doors, not just registering a folder', (
    tester,
  ) async {
    await _pumpChooser(tester, '');
    expect(find.text('Open a project I already have'), findsOneWidget);
    expect(find.text('Start a new project'), findsOneWidget);
  });

  testWidgets('each door returns its own answer', (tester) async {
    expect(await _pumpChooser(tester, 'Open a project I already have'), 'open');
    expect(await _pumpChooser(tester, 'Start a new project'), 'create');
  });

  testWidgets('cancel returns nothing, so no dialog follows', (tester) async {
    expect(await _pumpChooser(tester, 'Cancel'), isNull);
  });
}

void _queueButtonTests() {
  // Reported: "when pressing Interrupt on queue it doesn't actually send it,
  // but it interrupts it, there's also a Send now option. isn't that
  // redundant?" It was. Interrupt only stopped the turn and sent nothing —
  // exactly what the composer's Stop button already does — and sitting beside
  // "Send now" it made that button look like it would not interrupt.
  //
  // The real dialog needs a live bridge and a session index, so this reads the
  // source instead of pumping it. That is weaker than driving the widget, and
  // it is stated rather than hidden: it catches the button coming back, not
  // every way the behaviour could regress.
  final source = File('lib/main.dart').readAsStringSync();
  final dialog = source.substring(
    source.indexOf('class _QueueDialogState'),
    source.indexOf('class _QueueDialogState') + 20000,
  );

  test('the queue window no longer has a stop-only button', () {
    expect(dialog.contains("label: const Text('Interrupt')"), isFalse);
    // Word-boundary on purpose: this guards the DELETED queue-dialog button's
    // `onInterrupt`, not the composer's live `onInterruptAndSend` (the red
    // button's send-past-the-queue, added 2026-09-08).
    expect(
      RegExp(r'onInterrupt\b').hasMatch(source),
      isFalse,
      reason: 'the removed button left its wiring behind',
    );
  });

  test('one button says both halves of what it does', () {
    expect(
      dialog.contains("label: Text(_busy ? 'Interrupt and send' : 'Send now')"),
      isTrue,
    );
  });

  test('a send that could not happen says so', () {
    // _drainQueue returns without a word when the session is still busy, so
    // the button looked like it had done nothing at all.
    expect(
      source.contains('The turn has not stopped yet'),
      isTrue,
      reason: 'the give-up path is silent again',
    );
  });
}

void _usageLimitWindowLabelTests() {
  // 2026-09-12: "this should not say current week twice. one of those
  // must be fable.. label it as fable." Claude now reports more than one
  // weekly window (general + Fable), and the compact hover card's short
  // label used to strip EVERY qualifier, collapsing both down to the
  // same bare "Current week" with no way to tell them apart.
  group('UsageLimitWindow.shortDisplayLabel', () {
    UsageLimitWindow window({required String purpose}) => UsageLimitWindow(
      label: 'week',
      usedPercent: 40,
      reset: 'Sep 14, 1pm',
      purpose: purpose,
    );

    test('the generic "(all models)" qualifier still drops, same as '
        'before', () {
      expect(
        window(purpose: 'Current week (all models)').shortDisplayLabel,
        'Current week',
      );
    });

    test('a specific qualifier like Fable is kept, not stripped down to '
        'the same bare label as the generic window', () {
      expect(
        window(purpose: 'Current week (Fable)').shortDisplayLabel,
        'Current week (Fable)',
      );
    });

    test('a label with no qualifier at all is unaffected', () {
      expect(
        window(purpose: 'Current session').shortDisplayLabel,
        'Current session',
      );
    });

    test('the general and Fable windows no longer read identically once '
        'both are shown side by side', () {
      final general = window(purpose: 'Current week (all models)');
      final fable = window(purpose: 'Current week (Fable)');
      expect(general.shortDisplayLabel, isNot(equals(fable.shortDisplayLabel)));
    });
  });
}
