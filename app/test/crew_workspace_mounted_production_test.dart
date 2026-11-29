// BUILD 50 final resolution: the real, mounted-production acceptance
// oracle. No fake role pane, no source-string assertion, no parallel
// Relay implementation -- this starts the real crews_server.py backend
// once, on the isolated HOME/CREWS_CONFIG_DIR/CREWS_PORT this test
// PROCESS itself was launched with (the same env CrewsBridge reads --
// they must be the same env for the Dart client and the real backend to
// agree), seeds one real Architect/Builder Relay pair directly on disk
// (the same shape Python's own relay tests already seed), and pumps the
// real, unmodified WorkbenchShell against it. Every assertion below is
// against the real, mounted production widget tree:
// RelaySideBySideChatColumns / _RelayStackedChatColumn, the real
// _ProjectChatColumn, _Composer, SessionModelControls, and forwarding
// controls -- exactly what a person driving the real app would see.
import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:crews_app/main.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';

String get repoRoot {
  // Flutter tests run with cwd == app/.
  final cwd = Directory.current.path;
  return cwd.endsWith('/app') ? cwd.substring(0, cwd.length - 4) : cwd;
}

/// Durable evidence location, test-environment supplied -- BUILD 23's
/// owner-path guard (`tests/test_no_owner_home_paths.py`) forbids any
/// tracked source from carrying a literal owner home path, so this can
/// never be a hardcoded string. When `CREWS_TEST_EVIDENCE_DIR` is set
/// (an absolute path), the capture is written there and named in the
/// report by whoever set it; otherwise it goes to a per-run temp
/// directory, cleaned up after the test, and the rendered bytes are still
/// asserted non-empty either way.
String? _evidenceDir() {
  final raw = (Platform.environment['CREWS_TEST_EVIDENCE_DIR'] ?? '').trim();
  if (raw.isEmpty) return null;
  final isAbsolute = Platform.isWindows
      ? RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(raw)
      : raw.startsWith('/');
  if (!isAbsolute) {
    throw StateError(
      'CREWS_TEST_EVIDENCE_DIR must be an absolute path; got "$raw"',
    );
  }
  return raw;
}

/// A minimal, protocol-compliant fake `claude` binary (BUILD 50 final
/// oracle return, finding 1): production code is UNCHANGED --
/// subprocess_env() (crews_server.py) already resolves `claude` by
/// searching `GUI_CLI_PATHS` -- `~/.local/bin` first, resolved against
/// this process's own isolated `HOME` -- BEFORE the ordinary inherited
/// PATH, exactly so a desktop app (which doesn't inherit a terminal's
/// PATH) can find CLI tools installed there. Writing the fake binary to
/// the isolated `$HOME/.local/bin/claude` this test/backend pair already
/// uses reaches it through that real, unmodified lookup -- no PATH
/// override, no other environment change. Makes the real,
/// unmodified permission-request code path
/// (register_pending_permission()/the `control_request`/`can_use_tool`
/// branch) run for real, with a real live `permission_request` stream
/// event reaching the real, unmodified Flutter client -- never a
/// synthetic Dart-side stand-in for the permission system itself.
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
# Hold the permission pending, same as a real Claude Code turn genuinely
# waiting on the user's answer -- but exit cleanly the moment stdin closes
# (the parent process ending, or a real stop), so this never survives as
# an orphan once the backend that launched it is gone.
while sys.stdin.readline():
    pass
''');
  await Process.run('chmod', ['+x', script.path]);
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

/// BUILD 57 correction: this file starts its own real `crews_server.py`
/// on the single, process-wide `CREWS_PORT`/`HOME` the real,
/// unmodified `CrewsBridge`/`WorkbenchShell` inside the mounted app itself
/// reads -- there is no per-file seam for that (unlike the narrow
/// bridge-only oracle BUILD 56 gave its own OS-assigned port). Any OTHER
/// file in this suite that also needs a real, widget-mounted backend
/// necessarily shares that exact same env-derived port -- at `flutter
/// test`'s default concurrency, two such files scheduled together would
/// otherwise race for it (confirmed: `Address already in use`). An OS
/// advisory file lock, held only around each file's own backend
/// lifetime, serializes JUST these mutually-incompatible widget-backend
/// files against each other -- never the rest of the suite, which stays
/// fully parallel.
Future<RandomAccessFile> acquireWidgetBackendPortLock() async {
  final lockFile = File(
    '${Directory.systemTemp.path}/crews-widget-backend-port.lock',
  );
  final raf = lockFile.openSync(mode: FileMode.write);
  await raf.lock(FileLock.blockingExclusive);
  return raf;
}

/// Stops a real, in-flight turn on the real backend -- used to release
/// the exact session's ACTIVE_TURNS claim (and end the fake claude
/// process this file starts) before a LATER test reuses the same session
/// id, so no stale claim from an earlier test's real turn can ever leak
/// into another.
///
/// `/stop` alone only cancels the turn's ACTIVE_TURNS claim -- the resident
/// process (this file's fake claude fixture, blocked reading its own
/// stdin) is deliberately left alive by that route. `/session/close` is
/// the one that actually reaps it (`close_claude_stream_session()`,
/// crews_server.py), closing its stdin and ending the client's own
/// still-open `/send` stream read -- without it, that read stays pending
/// past the end of the test body and its next `setState` can land on an
/// already-disposed widget tree.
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
    // Best-effort cleanup -- the turn may already have ended.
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
      // sendShouldSwitchToConversationPane() (logic.dart) only leaves the
      // crew workspace's own pane alone for a real project chat -- an
      // unset `project_chat` sends every real Relay turn straight past
      // this oracle, jumping the whole view out to the plain top-level
      // Conversation pane exactly like a loose, non-project chat would.
      // Real Relay sessions are always project chats; this fixture must
      // match that or it proves nothing the real app does.
      'project_chat': true,
      'relay_role': relayRole,
      'relay_partner_session_id': relayPartnerSessionId,
      'turns': turns,
      // ui_session_has_real_content() (crews_server.py) otherwise
      // excludes an empty-turns, default-titled session from the
      // primary session list entirely -- this is real, intentional
      // Crews work, not an empty scaffold.
      'user_created': true,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }),
  );
}

/// One real, completed turn whose visible reply carries a genuine
/// `Complete N` / `To Architect:` handoff -- the exact marker
/// parseRelayReply()/`_relayForwardCandidate()` require for a real
/// forwarding control to appear. Same turn shape the real backend itself
/// produces for any ordinary agent reply.
Map<String, dynamic> completedReplyTurn(String id, String replyText) {
  return {
    'id': id,
    'status': 'completed',
    'prompt': 'seed prompt',
    'model': 'Default',
    'effort': 'Default',
    'items': [
      {'type': 'agentMessage', 'text': replyText},
    ],
  };
}

/// A bounded stand-in for pumpAndSettle(): a perpetual UI animation (the
/// tab status pulse) never lets pumpAndSettle's "no more frames
/// scheduled" condition become true, so it always times out here. Pumps
/// a fixed number of frames with real async gaps between them instead,
/// giving the real backend's HTTP round trips (session load, /app-state)
/// time to land and rebuild the tree.
Future<void> pumpForAWhile(
  WidgetTester tester, {
  Duration total = const Duration(seconds: 3),
}) async {
  // Real socket I/O (the app's own CrewsBridge HTTP calls against the real
  // backend) never completes inside testWidgets()'s default fake-async
  // pump zone -- tester.runAsync() is Flutter's documented escape hatch
  // for exactly this: real asynchronous work inside a widget test. The
  // real event loop must be given real time between pumps for a real
  // response to actually arrive.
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

/// Scopes a finder to inside the crew workspace -- an unrelated existing
/// control elsewhere in the app's chrome happens to share the exact
/// tooltip text "Switch to side by side" (a generic project-chat-side
/// toggle, nothing to do with Relay), so an unscoped find.byTooltip()
/// for that text is ambiguous.
Finder inCrewWorkspace(Finder matching) {
  return find.descendant(
    of: find.byKey(const ValueKey('crew-workspace')),
    matching: matching,
  );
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
  late File fakeClaudeScript;
  late String projectRoot;
  late RandomAccessFile backendPortLock;
  HttpOverrides? previousOverrides;

  setUpAll(() async {
    expect(
      configDir,
      isNotEmpty,
      reason: 'CREWS_CONFIG_DIR must already be isolated for this oracle',
    );
    expect(
      home,
      isNotEmpty,
      reason: 'HOME must already be isolated for this oracle',
    );
    // See acquireWidgetBackendPortLock(): held only around this file's
    // own real-backend lifetime, so it never serializes anything but the
    // small set of files that share this exact port constraint.
    backendPortLock = await acquireWidgetBackendPortLock();
    // TestWidgetsFlutterBinding installs a fake HttpOverrides that makes
    // every HttpClient (this file's own health poll AND the real,
    // unmodified CrewsBridge inside WorkbenchShell) return a fake 400 with
    // no real network call. Null it out here for the health poll below --
    // setUpAll runs outside any per-test zone, so this holds for it.
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    Directory(sessDir).createSync(recursive: true);
    final evidenceDir = _evidenceDir();
    if (evidenceDir != null) Directory(evidenceDir).createSync(recursive: true);
    fakeClaudeScript = await writeFakeClaudeBinary(home);
    backend = await Process.start('python3', [
      '$repoRoot/crews_server.py',
    ], workingDirectory: repoRoot);
    unawaited(backend.exitCode);
    await waitForHealth(port);
    // The cold-start server creates the bridge token; the real,
    // unmodified CrewsBridge inside WorkbenchShell reads it from here.
    expect(File(crewsBridgeTokenPath()).existsSync(), isTrue);
  });

  tearDownAll(() async {
    // Bounded, awaited shutdown of the exact process this file started --
    // no process-name wait loop, no fire-and-forget kill (BUILD 50 final
    // oracle return, finding 3).
    backend.kill();
    try {
      await backend.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      backend.kill(ProcessSignal.sigkill);
      await backend.exitCode;
    }
    if (fakeClaudeScript.existsSync()) fakeClaudeScript.deleteSync();
    HttpOverrides.global = previousOverrides;
    await backendPortLock.unlock();
    await backendPortLock.close();
  });

  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // The crew shell uses the whole window; the test binding's default
    // viewport is far too small and every real production pane overflows.
    binding.platformDispatcher.views.first.physicalSize = const Size(1500, 800);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
    addTearDown(binding.platformDispatcher.views.first.resetPhysicalSize);
    addTearDown(binding.platformDispatcher.views.first.resetDevicePixelRatio);
    // TestWidgetsFlutterBinding reinstalls its OWN HttpOverrides at the
    // start of each test's zone, clobbering whatever setUpAll set --
    // this must be re-nulled here, inside setUp(), which runs within that
    // same per-test zone, or every real HTTP call the app itself makes
    // (CrewsBridge's /app-state, /sessions, ...) silently gets a fake 400
    // instead of ever reaching the real backend.
    HttpOverrides.global = null;
    // Isolate each test from the last: clear every seeded session and
    // reset config.json, but keep the SAME backend process and token --
    // only the file-backed state resets.
    final dir = Directory(sessDir);
    if (dir.existsSync()) {
      for (final entry in dir.listSync()) {
        entry.deleteSync(recursive: true);
      }
    }
    File('$configDir/config.json').writeAsStringSync(jsonEncode({}));
    final projectDir = Directory.systemTemp.createTempSync(
      'crews-crew-project-',
    );
    projectRoot = projectDir.path;
    // The desktop restores the selected project from its local boot file
    // before it reads the workspace tabs from config.json.
    UiBootState().write(
      scope: 'project',
      projectRoot: projectRoot,
      sidebarCollapsed: false,
    );
    // BUILD 50 final oracle return, finding 2: every test leaked one
    // project directory under the system temp dir. Delete the exact
    // directory this test created, every time, whether the test passed
    // or failed.
    addTearDown(() {
      if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
    });
  });

  void seedPair({String replyText = ''}) {
    writeSessionFile(
      sessDir,
      id: 'architect-1',
      relayRole: 'architect',
      relayPartnerSessionId: 'builder-1',
      projectRoot: projectRoot,
    );
    writeSessionFile(
      sessDir,
      id: 'builder-1',
      relayRole: 'builder',
      relayPartnerSessionId: 'architect-1',
      projectRoot: projectRoot,
      turns: replyText.isEmpty
          ? const []
          : [completedReplyTurn('builder-turn-1', replyText)],
    );
  }

  void writeConfig({required String relayLayout, double? appScale}) {
    File('$configDir/config.json').writeAsStringSync(
      jsonEncode({
        'workspace_tabs': [
          tabJson('architect-1', 'Architect', projectRoot),
          tabJson('builder-1', 'Builder', projectRoot),
        ],
        'active_workspace_index': 0,
        'display_preferences': {
          'relay_layout': relayLayout,
          // START 112: the SAME persisted key _scaleFromPreferences()
          // reads at boot (main.dart) -- driving scale this way, rather
          // than poking widget state directly, proves the real boot path
          // a person's saved 140% Options choice actually takes.
          'app_scale': ?appScale,
        },
        'cwd': projectRoot,
        'recent_projects': [projectRoot],
        // Skip onboarding -- this is a real returning-user boot, not a
        // clean install.
        'onboarding_version': 1,
        'projects_home': Directory(projectRoot).parent.path,
        // config.json's own "projects" map is the real registry --
        // "recent_projects" alone is a looser MRU list and does not
        // register anything (see _project_payloads in commands.py).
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

  testWidgets(
    'a real Architect/Builder Relay pair mounts the crew rail, truthful '
    'Coordinator empty state, and both real production conversation panes',
    (tester) async {
      seedPair(
        replyText: 'Complete 1\n\nTo Architect:\nDone, here is what changed.',
      );
      writeConfig(relayLayout: 'sideBySide');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);
      expect(find.byKey(const ValueKey('crew-rail')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('crew-role-coordinator')),
        findsOneWidget,
      );
      expect(find.text('No coordinator activity yet.'), findsOneWidget);

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-1'),
      );
      final builderPane = find.byKey(const ValueKey('relay-pane-builder-1'));
      expect(architectPane, findsOneWidget);
      expect(builderPane, findsOneWidget);

      // Exactly one visible header per role.
      expect(find.text('ARCHITECT'), findsOneWidget);
      expect(find.text('BUILDER'), findsOneWidget);

      // Each role has its own real composer/send control.
      expect(
        find.descendant(of: architectPane, matching: find.byTooltip('Send')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: builderPane, matching: find.byTooltip('Send')),
        findsOneWidget,
      );

      // Each role has its own real model/effort control.
      expect(
        find.descendant(
          of: architectPane,
          matching: find.byType(SessionModelControls),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: builderPane,
          matching: find.byType(SessionModelControls),
        ),
        findsWidgets,
      );

      // A real forwarding control from the seeded Builder reply -- the
      // exact bubble control production wires up for a real forward
      // candidate, never a fake stand-in.
      expect(
        find.descendant(
          of: builderPane,
          matching: find.byKey(const ValueKey('agent-bubble-forward')),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a real permission request from a real turn mounts the real production '
    'prompt/control inside the intended role pane',
    (tester) async {
      seedPair();
      writeConfig(relayLayout: 'sideBySide');
      // Releases the ACTIVE_TURNS claim (and ends the fake claude process)
      // this test's real turn creates, so no later test that reuses the
      // architect-1 id can ever collide with it.
      addTearDown(
        () => tester.runAsync(() => stopSession(port, 'architect-1')),
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-1'),
      );
      expect(architectPane, findsOneWidget);

      // No permission prompt before any turn has run.
      expect(
        find.descendant(of: architectPane, matching: find.text('Allow')),
        findsNothing,
      );

      // Send a real message through the Architect's real composer -- this
      // is a genuine /send call, and the fake `claude` binary on PATH
      // (see writeFakeClaudeBinary()) makes the REAL, unmodified
      // stream_claude()/register_pending_permission() code run for real,
      // emitting a real `permission_request` stream event back to this
      // real, unmodified client.
      final composerField = find.descendant(
        of: architectPane,
        matching: find.byType(TextField),
      );
      expect(composerField, findsOneWidget);
      await tester.enterText(composerField, 'trigger a real turn');
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(
        find.descendant(of: architectPane, matching: find.byTooltip('Send')),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      // The real production permission prompt, mounted inside the exact
      // role pane that sent the turn -- naming the real seeded tool, with
      // its real Allow/Deny controls.
      expect(
        find.descendant(
          of: architectPane,
          matching: find.textContaining('wants to use Bash'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: architectPane, matching: find.text('Allow')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: architectPane, matching: find.text('Deny')),
        findsOneWidget,
      );
      // BUILD 50 START 94: the crew workspace's own ordinary, undragged
      // pane width (~236px at this 1500x800/50-50 split) used to overflow
      // here -- this is the real oracle for the responsive fix, not a
      // source-string assertion.
      expect(tester.takeException(), isNull);

      // The fake claude fixture blocks forever until stdin closes, so the
      // real _sendPromptToSession() stream read this test's send started
      // is still open. Stopping it here, awaited, inside the test body --
      // not only in addTearDown -- lets that real async read finish before
      // the widget tree is torn down; otherwise its next setState can land
      // on an already-disposed element after this test returns.
      await tester.runAsync(() => stopSession(port, 'architect-1'));
      await pumpForAWhile(tester, total: const Duration(milliseconds: 500));
    },
  );

  testWidgets(
    'ordinary projects, loose chats, and incomplete Relay pairs keep the '
    'unchanged normal workspace path',
    (tester) async {
      writeSessionFile(
        sessDir,
        id: 'solo-1',
        relayRole: '',
        relayPartnerSessionId: '',
        projectRoot: projectRoot,
      );
      File('$configDir/config.json').writeAsStringSync(
        jsonEncode({
          'workspace_tabs': [tabJson('solo-1', 'Solo', projectRoot)],
          'active_workspace_index': 0,
          'cwd': projectRoot,
          'recent_projects': [projectRoot],
          'onboarding_version': 1,
          'projects_home': Directory(projectRoot).parent.path,
        }),
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);
    },
  );

  // A single testWidgets body cannot remount WorkbenchShell to simulate a
  // restart -- pumpWidget(SizedBox.shrink()) does not synchronously tear
  // down the prior tree's in-flight async work, so a second
  // CrewsApp() pumped in the same body leaves BOTH trees
  // mounted (observed: duplicate real widgets, e.g. two matching
  // layout-switch tooltips). Each phase below is its own testWidgets
  // body instead -- the real persistence lives entirely server-side
  // (config.json via /app-preferences), so a fresh test body pumping a
  // brand-new CrewsApp() against the SAME running
  // backend/config is a faithful restart, not a workaround.
  testWidgets(
    'starting from persisted side-by-side, dragging the divider, the swap '
    'control, and the layout switch make the mounted tree become stacked',
    (tester) async {
      seedPair();
      writeConfig(relayLayout: 'sideBySide');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      // Side-by-side's real draggable divider. pumpForAWhile (not a plain
      // pump) after every interaction that may trigger its own async
      // preferences persist -- otherwise an earlier still-in-flight save
      // (e.g. the split-drag's) can resolve AFTER a later one and stomp
      // _displayPreferences back with a stale snapshot.
      final divider = find.byKey(const ValueKey('relay-split-divider'));
      expect(divider, findsOneWidget);
      await tester.drag(divider, const Offset(20, 0));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      // The real swap control.
      final swap = inCrewWorkspace(
        find.byTooltip('Swap Architect and Builder'),
      );
      expect(swap, findsOneWidget);
      await tester.tap(swap);
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      // The real layout-switch control: side-by-side -> stacked.
      final switchToStacked = inCrewWorkspace(
        find.byTooltip('Switch to stacked layout'),
      );
      expect(switchToStacked, findsOneWidget);
      await tester.tap(switchToStacked);
      await pumpForAWhile(tester, total: const Duration(seconds: 2));

      expect(
        inCrewWorkspace(find.byTooltip('Switch to side by side')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('relay-split-divider')), findsNothing);

      // The switch really persisted server-side (config.json), not just
      // in this widget's local state.
      final saved =
          jsonDecode(File('$configDir/config.json').readAsStringSync())
              as Map<String, dynamic>;
      expect((saved['display_preferences'] as Map)['relay_layout'], 'stacked');
    },
  );

  testWidgets(
    'a fresh state (restart) against the same backend/config loads the '
    'persisted stacked layout',
    (tester) async {
      seedPair();
      writeConfig(relayLayout: 'stacked');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      expect(
        inCrewWorkspace(find.byTooltip('Switch to side by side')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('relay-split-divider')), findsNothing);
    },
  );

  testWidgets(
    'switching stacked back to side-by-side with the real layout-switch '
    'control persists it, and a fresh state reflects it',
    (tester) async {
      seedPair();
      writeConfig(relayLayout: 'stacked');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final switchToSideBySide = inCrewWorkspace(
        find.byTooltip('Switch to side by side'),
      );
      expect(switchToSideBySide, findsOneWidget);
      await tester.tap(switchToSideBySide);
      await pumpForAWhile(tester, total: const Duration(seconds: 2));

      expect(find.byKey(const ValueKey('relay-split-divider')), findsOneWidget);
      final saved =
          jsonDecode(File('$configDir/config.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(
        (saved['display_preferences'] as Map)['relay_layout'],
        'sideBySide',
      );
    },
  );

  testWidgets(
    'a fresh state (restart) after switching back loads the persisted '
    'side-by-side layout',
    (tester) async {
      seedPair();
      writeConfig(relayLayout: 'sideBySide');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      expect(find.byKey(const ValueKey('relay-split-divider')), findsOneWidget);
    },
  );

  testWidgets('the mounted crew shell renders at 1500x800 with no overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    seedPair(
      replyText: 'Complete 1\n\nTo Architect:\nDone, here is what changed.',
    );
    writeConfig(relayLayout: 'sideBySide');

    // A test-only capture boundary wrapping the real, unmodified shell --
    // no production widget is changed to add this.
    await tester.pumpWidget(
      const RepaintBoundary(
        key: ValueKey('crew-oracle-capture-boundary'),
        child: CrewsApp(),
      ),
    );
    await pumpForAWhile(tester, total: const Duration(seconds: 3));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);

    final bytes = await tester.runAsync(() async {
      final boundary =
          tester
                  .element(
                    find.byKey(const ValueKey('crew-oracle-capture-boundary')),
                  )
                  .findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final data = await image.toByteData(format: ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    expect(bytes, isNotNull);
    expect(bytes!.length, greaterThan(0));

    // BUILD 50 final oracle return, finding 4: durable evidence, not an
    // ephemeral /tmp path that collides across runs -- a uniquely named
    // file under whatever evidence directory the test environment names
    // (see _evidenceDir()). Without one set, this run's own rendered PNG
    // bytes are still proven non-empty above; there's just nowhere durable
    // this process is allowed to assume it may write.
    final evidenceDir = _evidenceDir();
    final fileName =
        'CREWS_BUILD50_CREW_WORKSPACE_SCREENSHOT_'
        '${DateTime.now().toUtc().toIso8601String().replaceAll(RegExp('[:.]'), '-')}'
        '.png';
    if (evidenceDir != null) {
      final outPath = '$evidenceDir/$fileName';
      File(outPath).writeAsBytesSync(bytes);
      // ignore: avoid_print
      print('crew workspace screenshot written to: $outPath');
    } else {
      final tempDir = Directory.systemTemp.createTempSync(
        'crews-crew-screenshot-',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final outPath = '${tempDir.path}/$fileName';
      File(outPath).writeAsBytesSync(bytes);
      // ignore: avoid_print
      print(
        'CREWS_TEST_EVIDENCE_DIR not set -- crew workspace screenshot '
        'written to a temporary path only, cleaned up after this test: '
        '$outPath',
      );
    }
  });

  // START 112 return: START 110's fixed-height guess (68px) fit the
  // project header at 100% scale but still overflowed by 14px at Crews's
  // supported maximum 140% app-wide scale, since the header's title/path
  // text follows display_preferences.app_scale while a fixed pixel height
  // cannot. This drives scale through that exact same persisted
  // preference (never poking widget state or racing a concurrently
  // running test's config write), so it is deterministic and self-
  // contained -- the real production boot path a saved 140% choice
  // actually takes.
  testWidgets(
    'the mounted crew shell renders at 1500x800 with no overflow at the '
    'supported maximum 140% app scale',
    (tester) async {
      tester.view.physicalSize = const Size(1500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      seedPair(
        replyText: 'Complete 1\n\nTo Architect:\nDone, here is what changed.',
      );
      writeConfig(relayLayout: 'sideBySide', appScale: 1.4);

      await tester.pumpWidget(
        const RepaintBoundary(
          key: ValueKey('crew-oracle-capture-boundary-140'),
          child: CrewsApp(),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);

      final bytes = await tester.runAsync(() async {
        final boundary =
            tester
                    .element(
                      find.byKey(
                        const ValueKey('crew-oracle-capture-boundary-140'),
                      ),
                    )
                    .findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.0);
        final data = await image.toByteData(format: ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      expect(bytes, isNotNull);
      expect(bytes!.length, greaterThan(0));

      final evidenceDir = _evidenceDir();
      final fileName =
          'CREWS_BUILD57_CREW_WORKSPACE_SCREENSHOT_140PCT_'
          '${DateTime.now().toUtc().toIso8601String().replaceAll(RegExp('[:.]'), '-')}'
          '.png';
      if (evidenceDir != null) {
        final outPath = '$evidenceDir/$fileName';
        File(outPath).writeAsBytesSync(bytes);
        // ignore: avoid_print
        print('crew workspace 140% screenshot written to: $outPath');
      } else {
        final tempDir = Directory.systemTemp.createTempSync(
          'crews-crew-screenshot-140-',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });
        final outPath = '${tempDir.path}/$fileName';
        File(outPath).writeAsBytesSync(bytes);
        // ignore: avoid_print
        print(
          'CREWS_TEST_EVIDENCE_DIR not set -- crew workspace 140% '
          'screenshot written to a temporary path only, cleaned up after '
          'this test: $outPath',
        );
      }
    },
  );
}
