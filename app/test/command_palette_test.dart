// Drives the command palette through the Flutter engine (no OS input / no
// compositor) — the correct way to have full control of the native app's UI.
// Verifies the palette opens, lists agent-appropriate commands, filters, and
// returns the tapped command; and that bucket-(c)/(N/A) commands never appear.
import 'dart:async';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:crews_app/command_palette.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _session({String worktreeBranch = '', String agent = 'claude'}) =>
    CrewsSession.fromJson({
      'id': 'sess-1',
      'title': 'test',
      'agent': agent,
      'worktree_branch': worktreeBranch,
    });

/// BUILD 42: the REAL production parser, not a raw-constructor bypass.
/// CrewsSession.fromJson() runs every agent string through normalizeAgent(),
/// which maps a literally blank agent to 'claude' for `agent` -- but
/// `rawAgent` keeps the exact, unnormalized value the backend sent. A
/// session created before any assistant was chosen produces
/// `agent == 'claude'` (normalized) and `rawAgent == ''` (the honest
/// truth) through this SAME real parser InspectView is actually fed by
/// the bridge -- proving InspectView must consult `rawAgent`, not
/// `agent`, to tell a genuinely unselected session from a real Claude one.
CrewsSession _blankAgentSession() =>
    CrewsSession.fromJson({'id': 'sess-blank', 'title': 'test', 'agent': ''});

/// A real CrewsBridge subclass (not a fake protocol/interface) that counts
/// calls to the three agent-specific Inspect endpoints and always serves
/// git diff / file activity, so a test can assert BUILD 34's exact claim:
/// zero agent-specific calls for an unsupported assistant, while session
/// -level data still loads. When `failAgentCallsWith` is set, the three
/// agent-specific calls throw it (never affecting gitDiff/fileActivity).
class _FakeInspectBridge extends CrewsBridge {
  _FakeInspectBridge({this.failAgentCallsWith});

  final Object? failAgentCallsWith;
  int mcpListCalls = 0;
  int agentDoctorCalls = 0;
  int hooksListCalls = 0;
  int gitDiffCalls = 0;
  int fileActivityCalls = 0;
  // BUILD 42: when set, every agent-specific call awaits this before
  // returning -- lets a test hold an in-flight (old-selection) response
  // open while the widget moves on to a newer selection, then release it
  // afterward to prove the stale result can never overwrite the new one.
  Completer<void>? gate;

  @override
  Future<List<Map<String, dynamic>>> mcpList(String agent) async {
    mcpListCalls++;
    if (gate != null) await gate!.future;
    if (failAgentCallsWith != null) throw failAgentCallsWith!;
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> agentDoctor(String agent) async {
    agentDoctorCalls++;
    if (gate != null) await gate!.future;
    if (failAgentCallsWith != null) throw failAgentCallsWith!;
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> hooksList(String agent) async {
    hooksListCalls++;
    if (gate != null) await gate!.future;
    if (failAgentCallsWith != null) throw failAgentCallsWith!;
    return [];
  }

  @override
  Future<GitDiffResult> gitDiff(String sessionId) async {
    gitDiffCalls++;
    return GitDiffResult.fromJson({
      'ok': true,
      'cwd': '/tmp/project',
      'branch': 'main',
      'files': [
        {'status': 'M', 'path': 'lib/foo.dart'},
      ],
      'diff': '',
      'truncated': false,
      'error': '',
    });
  }

  @override
  Future<FileActivityResult> fileActivity(String sessionId) async {
    fileActivityCalls++;
    return FileActivityResult.empty;
  }
}

/// BUILD 42: serves an arbitrary, ok:false GitDiffResult carrying
/// whatever raw `error` text the backend returned -- proves
/// InspectView._gitDiffSection() maps a failed result to one of the two
/// fixed plain messages and never displays diff.error verbatim.
class _RawGitErrorInspectBridge extends CrewsBridge {
  _RawGitErrorInspectBridge({required this.rawGitError});

  final String rawGitError;

  @override
  Future<List<Map<String, dynamic>>> mcpList(String agent) async => [];

  @override
  Future<List<Map<String, dynamic>>> agentDoctor(String agent) async => [];

  @override
  Future<List<Map<String, dynamic>>> hooksList(String agent) async => [];

  @override
  Future<GitDiffResult> gitDiff(String sessionId) async {
    return GitDiffResult.fromJson({
      'ok': false,
      'cwd': '/tmp/project',
      'branch': '',
      'files': [],
      'diff': '',
      'truncated': false,
      'error': rawGitError,
    });
  }

  @override
  Future<FileActivityResult> fileActivity(String sessionId) async =>
      FileActivityResult.empty;
}

/// BUILD 46: serves the real success-shaped GitDiffResult a valid Git
/// repository before its first commit produces -- ok:true, no_commits_yet,
/// real status rows preserved, no diff content. Proves InspectView renders
/// the fixed no-commits sentence AND the real file rows together, not one
/// in place of the other.
class _UnbornRepoInspectBridge extends CrewsBridge {
  @override
  Future<List<Map<String, dynamic>>> mcpList(String agent) async => [];

  @override
  Future<List<Map<String, dynamic>>> agentDoctor(String agent) async => [];

  @override
  Future<List<Map<String, dynamic>>> hooksList(String agent) async => [];

  @override
  Future<GitDiffResult> gitDiff(String sessionId) async {
    return GitDiffResult.fromJson({
      'ok': true,
      'cwd': '/tmp/project',
      'branch': 'main',
      'files': [
        {'status': '??', 'path': 'first.txt'},
      ],
      'diff': '',
      'truncated': false,
      'error': '',
      'no_commits_yet': true,
    });
  }

  @override
  Future<FileActivityResult> fileActivity(String sessionId) async =>
      FileActivityResult.empty;
}

/// Pumps a host with one button that opens the palette for [agent], and
/// returns a getter for whatever the palette resolved to.
Future<AgentCommand? Function()> _openPaletteFor(
  WidgetTester tester,
  String agent,
) async {
  AgentCommand? selected;
  var resolved = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              selected = await showCommandPalette(context, agent: agent);
              resolved = true;
            },
            child: const Text('OPEN-PALETTE'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('OPEN-PALETTE'));
  await tester.pumpAndSettle();
  return () => resolved ? selected : null;
}

void main() {
  testWidgets('palette opens and lists Claude commands', (tester) async {
    await _openPaletteFor(tester, 'claude');

    // The dialog is up (its search field is present).
    expect(find.byType(TextField), findsOneWidget);
    // Bucket-(a)/(b) commands available to claude.
    // 'Model & effort' was removed: pressing it only said the controls were
    // in the composer box, which is a signpost, not a command.
    expect(find.text('Model & effort'), findsNothing);
    expect(find.text('New chat (keep session)'), findsOneWidget);
    expect(find.text('Compact context'), findsOneWidget);
    expect(find.text('Review changes'), findsOneWidget);
    expect(find.text('Init project memory file'), findsOneWidget);
    expect(find.text('Inspect (MCP · diff · doctor · hooks)'), findsOneWidget);
  });

  testWidgets('typing in the search box filters the list', (tester) async {
    await _openPaletteFor(tester, 'claude');

    await tester.enterText(find.byType(TextField), 'inspect');
    await tester.pump();

    expect(find.text('Inspect (MCP · diff · doctor · hooks)'), findsOneWidget);
    expect(find.text('Compact context'), findsNothing);
    expect(find.text('New chat (keep session)'), findsNothing);
  });

  testWidgets('tapping a command resolves the palette to it', (tester) async {
    final result = await _openPaletteFor(tester, 'claude');

    await tester.tap(find.text('New chat (keep session)'));
    await tester.pumpAndSettle();

    final selected = result();
    expect(selected, isNotNull);
    expect(selected!.id, 'new-chat');
    expect(selected.kind, CommandKind.resetContext);
  });

  testWidgets('Gemini does not get claude-only commands (no fake buttons)', (
    tester,
  ) async {
    await _openPaletteFor(tester, 'gemini');

    // Compact (claude-only) and Review (claude/codex only) must be absent.
    expect(find.text('Compact context'), findsNothing);
    expect(find.text('Review changes'), findsNothing);
    // But all-agent commands are still offered.
    expect(find.text('New chat (keep session)'), findsOneWidget);
    expect(find.text('Init project memory file'), findsOneWidget);
    expect(find.text('Inspect (MCP · diff · doctor · hooks)'), findsOneWidget);
  });

  test('FileActivityResult keeps the backend authoritative totals', () {
    final r = FileActivityResult.fromJson({
      'files': [
        {'path': '/a.py', 'reads': 2, 'writes': 0},
        {'path': '/b.py', 'reads': 0, 'writes': 3},
      ],
      // Totals cover the FULL set even when 'files' is capped — must not be
      // recomputed from the (possibly truncated) list.
      'files_written': 120,
      'files_read': 330,
      'total_files': 450,
    });
    expect(r.files.length, 2);
    expect(r.filesWritten, 120);
    expect(r.filesRead, 330);
    expect(r.totalFiles, 450);
    expect(FileActivityResult.empty.totalFiles, 0);
  });

  test('WorktreeActionResult.summary reads the right outcome', () {
    final conflict = WorktreeActionResult.fromJson({
      'ok': false,
      'merged': false,
      'conflicts': ['a.txt', 'b.txt'],
    });
    expect(conflict.summary, contains('Merge conflict in 2 file(s)'));
    expect(conflict.summary, contains('a.txt'));
    expect(conflict.summary, contains('aborted'));

    final error = WorktreeActionResult.fromJson({
      'ok': false,
      'error': 'source repo has uncommitted changes',
    });
    expect(error.summary, 'source repo has uncommitted changes');

    final merged = WorktreeActionResult.fromJson({
      'ok': true,
      'merged': true,
      'note': 'Merged crews/worker-abc into main',
    });
    expect(merged.summary, 'Merged crews/worker-abc into main');
  });

  testWidgets('Inspect shows the review bar only for worker sessions', (
    tester,
  ) async {
    // A worker session (has an isolated worktree branch) gets the review bar.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectView(
            bridge: CrewsBridge(),
            session: _session(worktreeBranch: 'crews/worker-abc'),
          ),
        ),
      ),
    );
    await tester.pump(); // let the (token-less) refresh throw + settle to error
    expect(find.text('Review & merge'), findsOneWidget);
    expect(find.text('Merge to source'), findsOneWidget);
    expect(find.text('Commit changes'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    // File-level traceability section renders (empty state without a backend).
    expect(find.text('Files touched'), findsOneWidget);
    expect(find.text('No file activity recorded yet'), findsOneWidget);

    // A plain session (no worktree) must NOT get merge controls.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectView(bridge: CrewsBridge(), session: _session()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Review & merge'), findsNothing);
    expect(find.text('Merge to source'), findsNothing);
    expect(find.text('Discard'), findsNothing);
  });

  test('AgentCommand.enabledFor matches the bucketing', () {
    final compact = kAgentCommands.firstWhere((c) => c.id == 'compact');
    expect(compact.enabledFor('claude'), isTrue);
    expect(compact.enabledFor('gemini'), isFalse);
    expect(compact.enabledFor('codex'), isFalse);

    final review = kAgentCommands.firstWhere((c) => c.id == 'review');
    expect(review.enabledFor('claude'), isTrue);
    expect(review.enabledFor('codex'), isTrue);
    expect(review.enabledFor('gemini'), isFalse);

    final inspect = kAgentCommands.firstWhere((c) => c.id == 'inspect');
    for (final a in ['claude', 'codex', 'gemini']) {
      expect(inspect.enabledFor(a), isTrue, reason: 'inspect is all-agent');
    }
  });

  testWidgets(
    'a blank assistant skips agent-specific calls, still loads project data, '
    'shows guidance, and is never labeled Claude',
    (tester) async {
      final fake = _FakeInspectBridge();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(bridge: fake, session: _blankAgentSession()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(fake.mcpListCalls, 0);
      expect(fake.agentDoctorCalls, 0);
      expect(fake.hooksListCalls, 0);
      expect(fake.gitDiffCalls, 1);
      expect(fake.fileActivityCalls, 1);

      // Confirm the fixture actually IS what production parses a blank
      // agent into: normalized 'claude' for `agent`, but an honestly
      // empty `rawAgent` -- the exact split InspectView must consult.
      final session = _blankAgentSession();
      expect(session.agent, 'claude');
      expect(session.rawAgent, isEmpty);

      // The heading must not claim Claude for an assistant that was never
      // chosen.
      expect(find.text('Inspect · Claude'), findsNothing);
      expect(find.textContaining('Claude'), findsNothing);
      expect(find.text('Inspect · Choose an assistant'), findsOneWidget);

      // Calm, visible (rendered text, not tooltip-only) guidance.
      expect(
        find.byKey(const ValueKey('inspect-choose-assistant-guidance')),
        findsOneWidget,
      );
      expect(
        find.text('Choose an assistant in Conversation to inspect its setup.'),
        findsOneWidget,
      );

      // Session/project data that doesn't depend on an assistant still
      // loaded: the fake's git diff (a real "main" branch with a changed
      // file) is on screen.
      expect(find.text('Branch'), findsOneWidget);
      expect(find.text('No file activity recorded yet'), findsOneWidget);

      // No agent-specific sections/rows for the assistant that was never
      // asked about.
      expect(find.text('MCP servers'), findsNothing);
      expect(find.text('Doctor'), findsNothing);
      expect(find.text('Hooks'), findsNothing);
    },
  );

  testWidgets('a real, selected Claude session requests all three endpoints', (
    tester,
  ) async {
    final fake = _FakeInspectBridge();
    final claude = CrewsSession.fromJson({
      'id': 'sess-claude',
      'title': 'test',
      'agent': 'claude',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectView(bridge: fake, session: claude),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(fake.mcpListCalls, 1);
    expect(fake.agentDoctorCalls, 1);
    expect(fake.hooksListCalls, 1);
    expect(find.text('Inspect · Claude'), findsOneWidget);
  });

  testWidgets(
    'selecting Claude from blank on the SAME session loads the selected '
    "endpoints, and a deferred old response can't overwrite a newer selection",
    (tester) async {
      final fake = _FakeInspectBridge();
      final blank = CrewsSession.fromJson({
        'id': 'sess-race',
        'title': 'test',
        'agent': '',
      });
      final claude = CrewsSession.fromJson({
        'id': 'sess-race',
        'title': 'test',
        'agent': 'claude',
      });
      final key = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(key: key, bridge: fake, session: blank),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(fake.mcpListCalls, 0);

      // Select Claude on the SAME session id, holding its response open.
      fake.gate = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(key: key, bridge: fake, session: claude),
          ),
        ),
      );
      await tester.pump();
      expect(fake.mcpListCalls, 1, reason: 'the selection must load Claude');

      // Before that response resolves, switch BACK to blank on the same
      // session (a newer selection than the still-pending Claude one).
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(key: key, bridge: fake, session: blank),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Now release the stale Claude response.
      fake.gate!.complete();
      await tester.pump();
      await tester.pump();

      // The stale, deferred Claude response must never have overwritten
      // the current (blank) guidance state.
      expect(find.text('Inspect · Choose an assistant'), findsOneWidget);
      expect(find.text('MCP servers'), findsNothing);
    },
  );

  testWidgets('a supported assistant whose refresh fails shows one plain retry '
      'sentence, never raw HTTP/JSON diagnostic content', (tester) async {
    final fake = _FakeInspectBridge(
      failAgentCallsWith: const HttpException(
        'GET /mcp/list failed 404: '
        '{"ok": false, "error": "unknown agent: sentinel-agent-9f2a"}',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InspectView(
            bridge: fake,
            session: _session(agent: 'claude'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // The three agent-specific calls were attempted (this IS a supported
    // assistant), and failed.
    expect(fake.mcpListCalls, 1);
    expect(fake.agentDoctorCalls, 1);
    expect(fake.hooksListCalls, 1);

    // Find the actual error text node(s) and check their content directly.
    final errorTextWidgets = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .where((data) => data.toLowerCase().contains('refresh'))
        .toList();
    expect(
      errorTextWidgets,
      isNotEmpty,
      reason: 'expected a plain, actionable refresh sentence somewhere',
    );
    for (final data in errorTextWidgets) {
      expect(data, isNot(contains('HttpException')));
      expect(data, isNot(contains('sentinel-agent')));
      expect(data, isNot(contains('GET ')));
      expect(data, isNot(contains('/mcp/list')));
      expect(data, isNot(contains('404')));
      expect(data, isNot(contains('{')));
      expect(data, isNot(contains('"ok"')));
    }

    // No raw diagnostic content anywhere on the whole pane, not just in
    // the lines mentioning "refresh".
    final allText = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .join('\n');
    expect(allText, isNot(contains('HttpException')));
    expect(allText, isNot(contains('sentinel-agent')));
    expect(allText, isNot(contains('GET /mcp/list')));
    expect(allText, isNot(contains('404')));
    expect(allText, isNot(contains('{"ok"')));
  });

  testWidgets(
    'an arbitrary raw failed GitDiffResult never displays its own error '
    'text -- only the fixed plain guidance appears',
    (tester) async {
      final fake = _RawGitErrorInspectBridge(
        rawGitError: 'fatal: bad object HEAD\nusage: git diff [options]',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(
              bridge: fake,
              session: _session(agent: 'claude'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final allText = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .join('\n');
      expect(allText, isNot(contains('fatal:')));
      expect(allText, isNot(contains('usage:')));
      expect(allText, isNot(contains('bad object')));
      expect(
        find.text("Could not read this folder's Git changes."),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the known no-Git-history GitDiffResult shows its own exact plain message',
    (tester) async {
      final fake = _RawGitErrorInspectBridge(
        rawGitError: 'This folder has no Git history to inspect.',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(
              bridge: fake,
              session: _session(agent: 'claude'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.text('This folder has no Git history to inspect.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a valid repository with no commits yet shows the fixed no-commits sentence and its real untracked file row',
    (tester) async {
      final fake = _UnbornRepoInspectBridge();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(
              bridge: fake,
              session: _session(agent: 'claude'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('This repository has no commits yet.'), findsOneWidget);
      expect(find.text('first.txt'), findsOneWidget);
      expect(find.textContaining('??'), findsOneWidget);
    },
  );
}
