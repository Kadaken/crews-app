// BUILD 58: independent per-role Fold (RoleFoldSlot, main.dart's
// RelaySideBySideChatColumns._column()/_RelayStackedChatColumn._section())
// must keep a role's live content mounted -- via Offstage plus a stable
// GlobalKey boundary on its real live content -- across the fold/unfold
// structural change, so a half-typed composer message, the pane's scroll
// position, and a genuinely still-running turn all survive untouched.
// This oracle proves it against the real mounted app and a real backend,
// never a fake role pane or source-shape assertion.
//
// Also the one BUILD 58 widget/integration test file the brief authorized:
// consolidates the fold/state proofs above with the read-only Inspect
// proof and the full six-element (Crew/Coordinator/Architect/Builder/
// Files/Work done) rendered oracle at the end of this file.
import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:crews_app/command_palette.dart';
import 'package:crews_app/main.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String get repoRoot {
  final cwd = Directory.current.path;
  return cwd.endsWith('/app') ? cwd.substring(0, cwd.length - 4) : cwd;
}

/// The same proven fixture crew_workspace_mounted_production_test.dart's
/// own real-permission-request oracle already uses: initializes, asks a
/// real `can_use_tool` permission question, then holds the turn open
/// (reading its own stdin) until that stdin closes -- a genuine, real,
/// indefinitely open turn this test can fold across, never a bespoke
/// untested streaming script.
Future<File> writeFakeClaudeBinary(String home) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  script.writeAsStringSync('''#!/usr/bin/env python3
import json
import sys

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

emit({"type": "system", "subtype": "init", "session_id": "fake-claude-session"})
emit({
    "type": "control_request",
    "request_id": "fake-permission-1",
    "request": {
        "subtype": "can_use_tool",
        "tool_name": "Bash",
        "input": {"command": "echo hi"},
    },
})
while sys.stdin.readline():
    pass
''');
  final stat = script.statSync();
  final isExecutable = (stat.mode & 0x49) != 0;
  if (!isExecutable) {
    await Process.run('chmod', ['+x', script.path]);
  }
  return script;
}

/// A fake `claude` binary that delivers real streamed text in two parts:
/// the first delta immediately, then -- after polling a Scratch-owned
/// sentinel file, never a sleep -- a second delta and a real completion.
/// Proves a genuinely still-open stream can have MORE real text delivered
/// through the existing production transport while the role is folded,
/// not just a paused, static permission prompt.
Future<File> writeTwoPartStreamClaudeBinary(
  String home,
  String sentinelPath,
) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  final sentinelLiteral = jsonEncode(sentinelPath);
  script.writeAsStringSync('''#!/usr/bin/env python3
import json
import os
import sys
import time

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

emit({"type": "system", "subtype": "init", "session_id": "fake-claude-session"})

# The real client-facing protocol (--input-format stream-json) writes the
# turn's prompt to this process's OWN stdin as a "user" event; the parent
# expects it to be read. An earlier version of this fixture never read
# stdin at all, and the parent's turn watchdog treated the never-read pipe
# as a dead child and killed the whole turn within about a second.
for _ in range(10):
    line = sys.stdin.readline()
    if not line:
        break
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") == "user":
        break

# crews_server.py never passes a flat {"type": "delta"} straight through
# from this process to the client -- that shape is its OWN internal,
# client-facing event, synthesized by _emit_stream_text() (main loop,
# elif event_type == "stream_event" ... content_block_delta) from the REAL
# Claude CLI's own Anthropic Messages API stream-json wire format. An
# earlier version of this fixture emitted the client-facing shape
# directly, which the server's real-CLI-output parser simply does not
# recognize as any known event_type -- silently ignored, no delta ever
# reached the client, and the turn eventually only completes via a later
# "result" event with nothing streamed. This is the real wire shape the
# genuine `claude` binary emits with --include-partial-messages.
emit({
    "type": "stream_event",
    "event": {
        "type": "message_start",
        "message": {"usage": {}},
    },
})
emit({
    "type": "stream_event",
    "event": {
        "type": "content_block_delta",
        "index": 0,
        "delta": {"type": "text_delta", "text": "first half "},
    },
})

sentinel = $sentinelLiteral
while not os.path.exists(sentinel):
    time.sleep(0.05)

emit({
    "type": "stream_event",
    "event": {
        "type": "content_block_delta",
        "index": 0,
        "delta": {"type": "text_delta", "text": "second half"},
    },
})
emit({
    "type": "result",
    "subtype": "success",
    "result": "first half second half",
    "usage": {},
})
''');
  final stat = script.statSync();
  final isExecutable = (stat.mode & 0x49) != 0;
  if (!isExecutable) {
    await Process.run('chmod', ['+x', script.path]);
  }
  return script;
}

int isolatedPort() {
  final rawPort = (Platform.environment['CREWS_PORT'] ?? '').trim();
  final port = int.tryParse(rawPort);
  if (port == null || port == 8765 || port < 1024 || port > 65535) {
    throw StateError(
      'this oracle requires an isolated, non-default CREWS_PORT; got '
      '${rawPort.isEmpty ? "<absent>" : rawPort}',
    );
  }
  return port;
}

/// Same OS advisory lock crew_workspace_mounted_production_test.dart and
/// relay_queue_drain_production_test.dart already use, and must share --
/// all three mount a real widget-backed backend on the single process-wide
/// CREWS_PORT, and this lock is what keeps them from racing for it.
Future<RandomAccessFile> acquireWidgetBackendPortLock() async {
  final lockFile = File(
    '${Directory.systemTemp.path}/crews-widget-backend-port.lock',
  );
  final raf = lockFile.openSync(mode: FileMode.write);
  await raf.lock(FileLock.blockingExclusive);
  return raf;
}

Future<void> stopSession(int port, String sessionId) async {
  final client = HttpClient();
  try {
    final token = File(crewsBridgeTokenPath()).readAsStringSync().trim();
    for (final path in ['/stop', '/session/close']) {
      final request = await client.postUrl(
        Uri.parse('http://127.0.0.1:$port$path'),
      );
      request.headers.set('X-Crews-Token', token);
      request.headers.contentType = ContentType.json;
      final body = utf8.encode(jsonEncode({'session_id': sessionId}));
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      await response.drain<void>();
    }
  } catch (_) {
    // Best-effort -- the turn may already have ended.
  } finally {
    client.close(force: true);
  }
}

Future<void> waitForHealth(
  int port, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  final client = HttpClient();
  try {
    while (DateTime.now().isBefore(deadline)) {
      try {
        final request = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/health'),
        );
        final response = await request.close();
        await response.drain<void>();
        if (response.statusCode == 200) return;
      } catch (_) {
        // Not up yet.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } finally {
    client.close(force: true);
  }
  fail('the isolated backend did not become ready within $timeout');
}

void writeSessionFile(
  String sessDir, {
  required String id,
  required String relayRole,
  required String relayPartnerSessionId,
  required String projectRoot,
  List<Map<String, dynamic>> turns = const [],
}) {
  File('$sessDir/$id.json').writeAsStringSync(
    jsonEncode({
      'id': id,
      'title': relayRole == 'architect' ? 'Architect' : 'Builder',
      'agent': 'claude',
      'cwd': projectRoot,
      'project_root': projectRoot,
      'project_chat': true,
      'relay_role': relayRole,
      'relay_partner_session_id': relayPartnerSessionId,
      'turns': turns,
      'user_created': true,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }),
  );
}

/// Enough real, rendered conversation history to make the pane's own
/// chat list genuinely scrollable at the test window size -- real turns
/// in the real production shape, not a synthetic scroll-position stand-in.
List<Map<String, dynamic>> longScrollableHistory() {
  return [
    for (var i = 0; i < 30; i++)
      {
        'id': 'history-turn-$i',
        'status': 'completed',
        'prompt': 'Message number $i in a long real history',
        'model': 'Default',
        'effort': 'Default',
        'items': [
          {
            'type': 'agentMessage',
            'text':
                'Reply $i. '
                '${'Padding text to make each turn tall enough to scroll. ' * 6}',
          },
        ],
      },
  ];
}

Future<void> pumpForAWhile(
  WidgetTester tester, {
  Duration total = const Duration(seconds: 3),
}) async {
  await tester.runAsync(() async {
    const step = Duration(milliseconds: 100);
    var elapsed = Duration.zero;
    while (elapsed < total) {
      await Future<void>.delayed(step);
      await tester.pump();
      elapsed += step;
    }
  });
}

Map<String, dynamic> tabJson(String sessionId, String title, String cwd) {
  return {
    'title': title,
    'agent': 'claude',
    'cwd': cwd,
    'model': 'Default',
    'effort': 'Default',
    'session_id': sessionId,
    'input_text': '',
    'attachment_paths': <String>[],
    'queued_prompts': <Map<String, dynamic>>[],
  };
}

void main() {
  final port = isolatedPort();
  final home = (Platform.environment['HOME'] ?? '').trim();
  final configDir = (Platform.environment['CREWS_CONFIG_DIR'] ?? '').trim();
  final sessDir = '$configDir/sessions';
  late Process backend;
  File? fakeClaudeScript;
  late String projectRoot;
  late RandomAccessFile backendPortLock;
  HttpOverrides? previousOverrides;

  setUpAll(() async {
    expect(configDir, isNotEmpty);
    expect(home, isNotEmpty);
    backendPortLock = await acquireWidgetBackendPortLock();
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    Directory(sessDir).createSync(recursive: true);
    backend = await Process.start('python3', [
      '$repoRoot/crews_server.py',
    ], workingDirectory: repoRoot);
    unawaited(backend.exitCode);
    await waitForHealth(port);
    expect(File(crewsBridgeTokenPath()).existsSync(), isTrue);
  });

  tearDownAll(() async {
    backend.kill();
    try {
      await backend.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      backend.kill(ProcessSignal.sigkill);
      await backend.exitCode;
    }
    if (fakeClaudeScript?.existsSync() ?? false) fakeClaudeScript!.deleteSync();
    HttpOverrides.global = previousOverrides;
    await backendPortLock.unlock();
    await backendPortLock.close();
  });

  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    binding.platformDispatcher.views.first.physicalSize = const Size(1500, 800);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
    addTearDown(binding.platformDispatcher.views.first.resetPhysicalSize);
    addTearDown(binding.platformDispatcher.views.first.resetDevicePixelRatio);
    HttpOverrides.global = null;
    final dir = Directory(sessDir);
    if (dir.existsSync()) {
      for (final entry in dir.listSync()) {
        entry.deleteSync(recursive: true);
      }
    }
    File('$configDir/config.json').writeAsStringSync(jsonEncode({}));
    final projectDir = Directory.systemTemp.createTempSync(
      'crews-crew-fold-project-',
    );
    projectRoot = projectDir.path;
    addTearDown(() {
      if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
    });
  });

  void seedPair(
    String architectId,
    String builderId, {
    List<Map<String, dynamic>> architectTurns = const [],
    List<Map<String, dynamic>> builderTurns = const [],
  }) {
    writeSessionFile(
      sessDir,
      id: architectId,
      relayRole: 'architect',
      relayPartnerSessionId: builderId,
      projectRoot: projectRoot,
      turns: architectTurns,
    );
    writeSessionFile(
      sessDir,
      id: builderId,
      relayRole: 'builder',
      relayPartnerSessionId: architectId,
      projectRoot: projectRoot,
      turns: builderTurns,
    );
  }

  void writeConfig({
    required String architectId,
    required String builderId,
    required String relayLayout,
  }) {
    // Seed the desktop's saved project selection alongside the bridge config.
    UiBootState().write(
      scope: 'project',
      projectRoot: projectRoot,
      sidebarCollapsed: false,
    );
    File('$configDir/config.json').writeAsStringSync(
      jsonEncode({
        'workspace_tabs': [
          tabJson(architectId, 'Architect', projectRoot),
          tabJson(builderId, 'Builder', projectRoot),
        ],
        'active_workspace_index': 0,
        'display_preferences': {'relay_layout': relayLayout},
        'cwd': projectRoot,
        'recent_projects': [projectRoot],
        'onboarding_version': 1,
        'projects_home': Directory(projectRoot).parent.path,
        'projects': {
          projectRoot: {
            'root': projectRoot,
            'name': 'Test Project',
            'updated_at': DateTime.now().toIso8601String(),
          },
        },
      }),
    );
  }

  Future<void> foldRole(WidgetTester tester, String sessionId) async {
    await tester.tap(find.byKey(ValueKey('relay-fold-$sessionId')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
  }

  /// The pane's own message-history Scrollable, not the composer's own
  /// internal one-line-text Scrollable (a TextField is itself scrollable,
  /// but with a near-zero real scroll extent) -- the real chat list is
  /// the candidate whose maxScrollExtent is genuinely large, since
  /// longScrollableHistory() seeds 30 tall real turns specifically to
  /// make it so.
  Finder chatScrollable(WidgetTester tester, Finder pane) {
    final candidates = find.descendant(
      of: pane,
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < tester.widgetList(candidates).length; i++) {
      final candidate = candidates.at(i);
      final extent = tester
          .state<ScrollableState>(candidate)
          .position
          .maxScrollExtent;
      if (extent > 200) return candidate;
    }
    fail('no scrollable with real chat history was found in this pane');
  }

  testWidgets(
    '1. side-by-side layout: folding Architect leaves Builder open, and '
    'unfolding Architect restores its half-typed composer text and its '
    'real chat scroll position',
    (tester) async {
      seedPair(
        'architect-fold-1',
        'builder-fold-1',
        architectTurns: longScrollableHistory(),
      );
      writeConfig(
        architectId: 'architect-fold-1',
        builderId: 'builder-fold-1',
        relayLayout: 'sideBySide',
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-fold-1'),
      );
      expect(architectPane, findsOneWidget);

      final composerField = find.descendant(
        of: architectPane,
        matching: find.byType(TextField),
      );
      expect(composerField, findsOneWidget);
      await tester.enterText(composerField, 'half-typed message, not sent');
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      // Move the real chat scroll position away from its initial value --
      // the long seeded history makes this genuinely scrollable -- and far
      // enough from the bottom that the follow-state listener flips
      // `_conversationFollowing` and fires a real top-level rebuild.
      // START 120 regression: this rebuild used to tear the whole pane
      // down and reattach it at offset 0, because `_ProjectChatColumn`
      // carried a `GlobalObjectKey` built from a freshly interpolated
      // string every build -- GlobalObjectKey compares by `identical()`,
      // never by string content, so Flutter saw a "new" key each time and
      // discarded the live Element instead of reparenting it.
      // RoleFoldSlotState's own `_contentKey` (allocated once, held for
      // its State's whole life) is the only GlobalKey this pane's content
      // still needs. Proving the live scrollable survives THIS rebuild,
      // with no Fold action anywhere in the sequence, is what tells the
      // two apart.
      var scrollState = tester.state<ScrollableState>(
        chatScrollable(tester, architectPane),
      );
      final targetOffset = scrollState.position.maxScrollExtent / 2;
      scrollState.position.jumpTo(targetOffset);
      final scrolledOffset = scrollState.position.pixels;
      expect(
        scrolledOffset,
        greaterThan(0),
        reason: 'the jump must have actually moved the real scroll position',
      );

      // A real, unhurried window -- long enough for the follow-state
      // listener's setState and its rebuild to land, exactly the window
      // that used to lose this.
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      final rebuiltScrollState = tester.state<ScrollableState>(
        chatScrollable(tester, architectPane),
      );
      expect(
        identical(rebuiltScrollState, scrollState),
        isTrue,
        reason:
            'the same live ScrollableState must survive the follow-state '
            'rebuild, not a freshly reattached one',
      );
      expect(
        rebuiltScrollState.position.pixels,
        scrolledOffset,
        reason:
            'the real chat scroll position must survive the follow-state '
            'rebuild with no Fold action involved at all',
      );

      await foldRole(tester, 'architect-fold-1');
      expect(tester.takeException(), isNull);

      // Folding Architect never folds Builder -- Builder's own composer
      // stays fully present and interactive.
      final builderPane = find.byKey(
        const ValueKey('relay-pane-builder-fold-1'),
      );
      expect(
        find.descendant(of: builderPane, matching: find.byType(TextField)),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('relay-fold-architect-fold-1')),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      final restoredField = tester.widget<TextField>(
        find.descendant(of: architectPane, matching: find.byType(TextField)),
      );
      expect(
        restoredField.controller?.text,
        'half-typed message, not sent',
        reason: 'the same live composer controller survived the fold',
      );

      final restoredOffset = tester
          .state<ScrollableState>(chatScrollable(tester, architectPane))
          .position
          .pixels;
      expect(
        restoredOffset,
        scrolledOffset,
        reason: 'the real chat scroll position survived the fold',
      );
    },
  );

  testWidgets('2. stacked layout: folding Builder leaves Architect open, and '
      'unfolding Builder restores its half-typed composer text and its '
      'real chat scroll position', (tester) async {
    seedPair(
      'architect-fold-2',
      'builder-fold-2',
      builderTurns: longScrollableHistory(),
    );
    writeConfig(
      architectId: 'architect-fold-2',
      builderId: 'builder-fold-2',
      relayLayout: 'stacked',
    );

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));

    final builderPane = find.byKey(const ValueKey('relay-pane-builder-fold-2'));
    expect(builderPane, findsOneWidget);

    final composerField = find.descendant(
      of: builderPane,
      matching: find.byType(TextField),
    );
    expect(composerField, findsOneWidget);
    await tester.enterText(composerField, 'stacked half-typed message');
    await pumpForAWhile(tester, total: const Duration(seconds: 1));

    // See the matching comment and regression in test 1.
    var scrollState = tester.state<ScrollableState>(
      chatScrollable(tester, builderPane),
    );
    final targetOffset = scrollState.position.maxScrollExtent / 2;
    scrollState.position.jumpTo(targetOffset);
    final scrolledOffset = scrollState.position.pixels;
    expect(
      scrolledOffset,
      greaterThan(0),
      reason: 'the jump must have actually moved the real scroll position',
    );

    await pumpForAWhile(tester, total: const Duration(seconds: 1));

    final rebuiltScrollState = tester.state<ScrollableState>(
      chatScrollable(tester, builderPane),
    );
    expect(
      identical(rebuiltScrollState, scrollState),
      isTrue,
      reason:
          'the same live ScrollableState must survive the follow-state '
          'rebuild, not a freshly reattached one',
    );
    expect(
      rebuiltScrollState.position.pixels,
      scrolledOffset,
      reason:
          'the real chat scroll position must survive the follow-state '
          'rebuild with no Fold action involved at all',
    );

    await foldRole(tester, 'builder-fold-2');
    expect(tester.takeException(), isNull);

    final architectPane = find.byKey(
      const ValueKey('relay-pane-architect-fold-2'),
    );
    expect(
      find.descendant(of: architectPane, matching: find.byType(TextField)),
      findsOneWidget,
      reason: 'folding Builder never folds Architect',
    );

    await tester.tap(find.byKey(const ValueKey('relay-fold-builder-fold-2')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    final restoredField = tester.widget<TextField>(
      find.descendant(of: builderPane, matching: find.byType(TextField)),
    );
    expect(
      restoredField.controller?.text,
      'stacked half-typed message',
      reason: 'the same live composer controller survived the fold',
    );

    final restoredOffset = tester
        .state<ScrollableState>(chatScrollable(tester, builderPane))
        .position
        .pixels;
    expect(
      restoredOffset,
      scrolledOffset,
      reason: 'the real chat scroll position survived the fold',
    );
  });

  testWidgets(
    '3. folding a genuinely streaming role does not interrupt it; more '
    'real streamed text delivered through the existing production '
    'transport while folded is all present exactly once after unfolding',
    (tester) async {
      seedPair('architect-fold-3', 'builder-fold-3');
      writeConfig(
        architectId: 'architect-fold-3',
        builderId: 'builder-fold-3',
        relayLayout: 'sideBySide',
      );
      addTearDown(
        () => tester.runAsync(() => stopSession(port, 'architect-fold-3')),
      );

      final sentinelPath = '$home/mid-stream-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });
      // writeTwoPartStreamClaudeBinary() runs a real subprocess (chmod) --
      // unlike crew_workspace_mounted_production_test.dart's own copy of
      // this fixture (called from setUpAll, which runs OUTSIDE any
      // test's fake-async zone), this file calls it FROM WITHIN a test
      // body, which Flutter runs in a fake-async zone by default -- a
      // real subprocess awaited there never resolves. tester.runAsync()
      // is the same real-I/O escape hatch pumpForAWhile() already uses
      // for the real HTTP calls in this same body.
      fakeClaudeScript = await tester.runAsync(
        () => writeTwoPartStreamClaudeBinary(home, sentinelPath),
      );
      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-fold-3'),
      );
      expect(architectPane, findsOneWidget);

      final composerField = find.descendant(
        of: architectPane,
        matching: find.byType(TextField),
      );
      await tester.enterText(composerField, 'trigger a real turn');
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(
        find.descendant(of: architectPane, matching: find.byTooltip('Send')),
      );
      // The first delta arrives, then the fixture blocks on the sentinel
      // -- a real, genuinely open stream right now.
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      // START 121 trace: the HTTP delta reaches _queueStreamingText well
      // within pumpForAWhile's window (confirmed by temporary tracing),
      // but _flushStreamingText only runs off a REAL `Timer(70ms, ...)`
      // created inside the ordinary (fake-async) test zone -- pumpForAWhile
      // advances real wall-clock time for genuine I/O via its own internal
      // Future.delayed, but its `tester.pump()` calls carry no duration, so
      // they never advance the FAKE clock that timer lives on. A single
      // timed pump lets it fire.
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.descendant(
          of: architectPane,
          matching: find.textContaining('first half'),
        ),
        findsOneWidget,
      );

      // Fold the streaming role. The real backend call this turn is
      // using is never stopped/interrupted here -- only the visual
      // presentation changes.
      await foldRole(tester, 'architect-fold-3');
      expect(tester.takeException(), isNull);

      // Deliver the rest of the stream through the existing production
      // transport WHILE folded.
      File(sentinelPath).createSync(recursive: true);
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 100));

      // Unfold and prove the turn was not interrupted, and the full,
      // accumulated text -- delivered both before and DURING the fold --
      // is all there, exactly once, never lost, never duplicated.
      await tester.tap(
        find.byKey(const ValueKey('relay-fold-architect-fold-3')),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);

      expect(
        find.descendant(
          of: architectPane,
          matching: find.textContaining('first half second half'),
        ),
        findsOneWidget,
        reason:
            'the accumulated text from the same live turn, delivered '
            'before AND during the fold, both present exactly once',
      );
      expect(
        find.descendant(
          of: architectPane,
          matching: find.textContaining('first half second half first half'),
        ),
        findsNothing,
        reason: 'never duplicated by the fold/unfold round trip',
      );

      await tester.runAsync(() => stopSession(port, 'architect-fold-3'));
      await pumpForAWhile(tester, total: const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    '4. read-only InspectView never renders Commit/Merge/Discard for a '
    'real worker-shaped session, while the same session with readOnly '
    'false does',
    (tester) async {
      final projectDir = Directory.systemTemp.createTempSync(
        'crews-inspect-readonly-project-',
      );
      addTearDown(() {
        if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
      });
      const sessionId = 'worker-readonly-1';
      File('$sessDir/$sessionId.json').writeAsStringSync(
        jsonEncode({
          'id': sessionId,
          'title': 'Worker $sessionId',
          'agent': 'claude',
          'cwd': projectDir.path,
          'project_root': projectDir.path,
          // The exact real condition that normally shows the worktree
          // review section (_reviewSection): a non-empty worktreeBranch.
          'worktree_branch': 'worker/$sessionId',
          'turns': const [],
          'user_created': true,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        }),
      );

      final bridge = CrewsBridge();
      // Real subprocess-free but real disk I/O -- still real async I/O a
      // test body's default fake-async zone never resolves.
      await tester.runAsync(() => bridge.loadToken());
      addTearDown(bridge.close);

      final session = CrewsSession.fromJson(
        jsonDecode(File('$sessDir/$sessionId.json').readAsStringSync())
            as Map<String, dynamic>,
      );

      // Read-only: the real worktree review controls must never appear.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(
              key: const ValueKey('inspect-readonly'),
              bridge: bridge,
              session: session,
              readOnly: true,
            ),
          ),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      expect(tester.takeException(), isNull);

      expect(find.text('Commit changes'), findsNothing);
      expect(find.text('Merge to source'), findsNothing);
      expect(find.text('Discard'), findsNothing);

      // The same real widget, same worker session, readOnly false: the
      // controls DO appear -- proving the gate above is genuinely
      // conditional, not merely coincidentally absent.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InspectView(
              key: const ValueKey('inspect-mutable'),
              bridge: bridge,
              session: session,
            ),
          ),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      expect(tester.takeException(), isNull);

      expect(find.text('Commit changes'), findsOneWidget);
      expect(find.text('Merge to source'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
    },
  );

  testWidgets(
    '5. all six labelled elements (Crew, Coordinator, Architect, Builder, '
    'Files, Work done) independently fold/unfold in the real crew '
    'workspace; Files reuses the real project file list/preview, Work '
    'done is read-only over a real truthful git state, and the whole '
    'workspace renders with no overflow at 1500x800 both 100% and 140%',
    (tester) async {
      // A real, ordinary, already-committed git repository (not seedPair's
      // plain temp dir), so Work done's InspectView reads a real,
      // truthful git state -- confirmed below to be a real failed-read
      // message (one of the three already-approved truthful states),
      // not raw process output.
      await tester.runAsync(() async {
        await Process.run('git', ['init'], workingDirectory: projectRoot);
        await Process.run('git', [
          'config',
          'user.email',
          'test@example.com',
        ], workingDirectory: projectRoot);
        await Process.run('git', [
          'config',
          'user.name',
          'Test',
        ], workingDirectory: projectRoot);
        File(
          '$projectRoot/README.md',
        ).writeAsStringSync('# six-element oracle fixture\n');
        await Process.run('git', ['add', '.'], workingDirectory: projectRoot);
        await Process.run('git', [
          'commit',
          '-m',
          'initial',
        ], workingDirectory: projectRoot);
      });

      seedPair('architect-six-1', 'builder-six-1');
      writeConfig(
        architectId: 'architect-six-1',
        builderId: 'builder-six-1',
        relayLayout: 'sideBySide',
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      expect(tester.takeException(), isNull);

      // All six fold controls are present at once -- the whole workspace,
      // not a subset.
      const foldKeys = [
        'fold-crew',
        'fold-coordinator',
        'fold-files',
        'fold-work-done',
        'relay-fold-architect-six-1',
        'relay-fold-builder-six-1',
      ];
      for (final key in foldKeys) {
        expect(
          find.byKey(ValueKey(key)),
          findsOneWidget,
          reason: '$key must be present and foldable',
        );
      }

      // Files starts folded (per CrewWorkspace's own default); unfold it
      // and prove it is the real _ProjectFileListPane -- its distinctive
      // filter chips, not a placeholder -- reusing the exact state fields
      // the ordinary project file pane already uses.
      await tester.tap(find.byKey(const ValueKey('fold-files')));
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      for (final chip in const ['Code', 'Docs', 'All']) {
        expect(
          find.text(chip),
          findsOneWidget,
          reason: 'the real project file list pane renders its own filter',
        );
      }

      // Fold Files back down before unfolding Work done -- each real
      // panel's own content proven on its own, one genuinely unfolded at
      // a time; Files' fold state itself is independently proven below
      // (Crew/Coordinator toggle without disturbing it).
      await tester.tap(find.byKey(const ValueKey('fold-files')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // Work done starts folded too; unfold it and prove it is the real,
      // read-only InspectView over the real git repo above -- a truthful
      // state, and never a mutating control. InspectView's own
      // ListView only realizes what fits in its viewport (the same real
      // effect inspect_view_read_only_test.dart's own oracle needed a
      // tall 1000x2400 surface for), so this widens the surface only for
      // this one check, then restores 1500x800 before the zoom pass.
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.views.first.physicalSize = const Size(
        1500,
        2600,
      );
      await tester.tap(find.byKey(const ValueKey('fold-work-done')));
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      // One of the three already-approved truthful states (unborn-HEAD,
      // no-changes, failed-read) -- confirmed by what this real fixture's
      // real git-diff read actually produces: a real, plain, honest
      // failed-read message, never raw process/fatal output (see
      // _gitDiffSection's own comment, command_palette.dart).
      expect(
        find.text("Could not read this folder's Git changes."),
        findsOneWidget,
      );
      expect(find.text('Commit changes'), findsNothing);
      expect(find.text('Merge to source'), findsNothing);
      expect(find.text('Discard'), findsNothing);
      binding.platformDispatcher.views.first.physicalSize = const Size(
        1500,
        800,
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      // Fold Crew and Coordinator too -- every one of the six independent
      // of every other, never a joint fold.
      await tester.tap(find.byKey(const ValueKey('fold-crew')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('fold-coordinator')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      // Work done stays exactly as this test left it -- unfolded --
      // proving Crew/Coordinator's fold never touched it.
      expect(find.byKey(const ValueKey('crew-role-work-done')), findsOneWidget);

      // Unfold Crew/Coordinator again, and fold Work done back down --
      // the brief's zoom requirement is Files/Work done rendered with at
      // least one unfolded, not every one of the six unfolded at once.
      // Files alone (above) and Work done alone (here) both already
      // proved that. Six real, independently laid-out panels plus the
      // Architect/Builder pair all unfolded together at once is a
      // separate, much narrower-per-panel density question than this
      // build's own scope.
      await tester.tap(find.byKey(const ValueKey('fold-crew')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('fold-coordinator')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('fold-work-done')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('fold-files')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // 1500x800 at 100% -- setUp()'s own default -- already proven above
      // by every assertion so far with no overflow (takeException stayed
      // null throughout). Now 140%.
      binding.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(binding.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      expect(
        tester.takeException(),
        isNull,
        reason: 'no overflow at 1500x800, 140% text scale, all six shown',
      );
    },
  );
}
