// BUILD 57 correction (Coordinator return, 2026-09-17): the real,
// mounted-production oracle for the durable pending/failed Relay
// delivery lifecycle. The blind Inspector's fake-level tests could not
// catch defect 1 (the queue popped and persisted the removal BEFORE
// dispatch knew the outcome) because nothing exercised the real
// `_drainQueueFor`/`_dispatchRelayQueuedPrompt` production code path.
// This file does: a real crews_server.py backend, a real seeded
// Architect/Builder Relay pair, a real blocking `claude` fixture to
// make a target genuinely busy on command, and real disk reads of the
// session files `_bridge.saveSessionQueue`/`markRelayForwarded` actually
// write to -- never a direct QueuedPrompt.fromJson() substitute and
// never an in-memory-only send fake.
import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String get repoRoot {
  final cwd = Directory.current.path;
  return cwd.endsWith('/app') ? cwd.substring(0, cwd.length - 4) : cwd;
}

/// A minimal, protocol-compliant fake `claude` binary that admits and then
/// blocks forever (holding the turn genuinely "busy" until its stdin
/// closes) -- the same real GUI_CLI_PATHS lookup BUILD 50's permission
/// fixture already established, reused here to make a real target
/// session genuinely busy on command, not merely `_sendingSessionIds`
/// locally faked.
///
/// Blocking is keyed to the prompt text itself (read from the real
/// stream-json `user` message this process's stdin actually receives),
/// not to every turn indiscriminately -- a turn whose prompt contains
/// ANY of [blockingMarkers] admits then blocks forever; any other turn
/// (the real handoff/kickoff a test needs to actually complete and
/// admit) finishes normally with a short reply.
Future<File> writeBlockingClaudeBinary(
  String home, {
  List<String> blockingMarkers = const ['hold this session busy'],
}) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  // jsonEncode of a list of strings is also valid Python list-of-str
  // literal syntax -- no separate template language needed.
  final markersLiteral = jsonEncode(blockingMarkers);
  script.writeAsStringSync('''#!/usr/bin/env python3
import json
import sys

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

emit({"type": "system", "subtype": "init", "session_id": "fake-claude-session"})

# The real client-facing protocol can write more than one line to stdin
# before the exact "user" turn message a bare first readline() would
# assume -- read lines (each a real BLOCKING readline(), waiting exactly
# as long as it genuinely takes; never a premature timeout that could
# mistake "not yet written" for "nothing more is coming") until a real
# "user"-typed message is found or stdin closes, and use ITS content --
# never line one unconditionally.
prompt = ""
for _ in range(10):
    line = sys.stdin.readline()
    if not line:
        break
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") != "user":
        continue
    message = event.get("message") or {}
    content = message.get("content")
    if isinstance(content, str):
        prompt = content
    elif isinstance(content, list):
        prompt = "".join(
            block.get("text", "") for block in content if isinstance(block, dict)
        )
    break

blocking_markers = $markersLiteral
if any(marker in prompt for marker in blocking_markers):
    while sys.stdin.readline():
        pass
else:
    emit({"type": "delta", "text": "ok", "replace": True})
    emit({"type": "done", "status": "completed"})
''');
  // Only chmod on first creation -- overwriting an already-executable
  // file's CONTENT via writeAsStringSync() keeps its existing mode bits
  // (same inode), so a caller rewriting this fixture mid-run (a
  // different blockingMarkers set for a later test) never needs a
  // second `chmod` subprocess at all.
  final stat = script.statSync();
  final isExecutable = (stat.mode & 0x49) != 0; // any of owner/group/other +x
  if (!isExecutable) {
    await Process.run('chmod', ['+x', script.path]);
  }
  return script;
}

/// A fake `claude` binary that initializes and then exits nonzero without
/// ever emitting a completion -- a real agent/backend failure, never a
/// killed transport. The real `crews_server.py` subprocess-exit check
/// (`process.returncode not in (0, None)`) turns this into a real
/// `RuntimeError`, which the turn handler turns into a real wire
/// `{"type": "error", ...}` event -- the backend PROCESS itself never
/// dies, so it stays able to service the follow-up `/session/queue`
/// durability write.
Future<File> writeFailingClaudeBinary(String home) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  script.writeAsStringSync('''#!/usr/bin/env python3
import json
import sys

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

emit({"type": "system", "subtype": "init", "session_id": "fake-claude-session"})
sys.stderr.write("fake agent failure: intentional nonzero exit\\n")
sys.stderr.flush()
sys.exit(1)
''');
  final stat = script.statSync();
  final isExecutable = (stat.mode & 0x49) != 0;
  if (!isExecutable) {
    await Process.run('chmod', ['+x', script.path]);
  }
  return script;
}

/// A fake `claude` binary that initializes, then blocks (genuinely, not a
/// sleep -- polling a Scratch-owned sentinel file) until the test releases
/// it, then exits nonzero exactly like [writeFailingClaudeBinary]. START
/// 106 needs a real, observable window between "admitted, sending" and
/// "confirmed failed" to prove the visible status during that window is
/// truthful (never an immediate false failure) -- a sleep of some
/// plausible duration could not guarantee the test's own assertion runs
/// inside that window; polling an explicit release file can.
Future<File> writeSentinelGatedFailingClaudeBinary(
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

sentinel = $sentinelLiteral
while not os.path.exists(sentinel):
    time.sleep(0.05)

sys.stderr.write("fake agent failure: intentional nonzero exit after release\\n")
sys.stderr.flush()
sys.exit(1)
''');
  final stat = script.statSync();
  final isExecutable = (stat.mode & 0x49) != 0;
  if (!isExecutable) {
    await Process.run('chmod', ['+x', script.path]);
  }
  return script;
}

/// A prompt-dependent fake `claude` binary that ALWAYS eventually succeeds
/// (emits a real completion), but a turn whose prompt contains ANY of
/// [blockingMarkers] first polls a Scratch-owned sentinel file (never a
/// sleep) before completing -- any other turn completes immediately. START
/// 108 needs exactly this: a keyed head that succeeds right away, and a
/// following ordinary item whose own real turn is genuinely still open
/// when the test makes its mid-flight assertions.
Future<File> writeSentinelGatedSucceedingClaudeBinary(
  String home,
  String sentinelPath, {
  List<String> blockingMarkers = const ['hold this session busy'],
}) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  final markersLiteral = jsonEncode(blockingMarkers);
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

prompt = ""
for _ in range(10):
    line = sys.stdin.readline()
    if not line:
        break
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") != "user":
        continue
    message = event.get("message") or {}
    content = message.get("content")
    if isinstance(content, str):
        prompt = content
    elif isinstance(content, list):
        prompt = "".join(
            block.get("text", "") for block in content if isinstance(block, dict)
        )
    break

blocking_markers = $markersLiteral
sentinel = $sentinelLiteral
if any(marker in prompt for marker in blocking_markers):
    while not os.path.exists(sentinel):
        time.sleep(0.05)

emit({"type": "delta", "text": "ok", "replace": True})
emit({"type": "done", "status": "completed"})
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

/// This file starts its own real `crews_server.py` on the single,
/// process-wide `CREWS_PORT`/`HOME` the real, unmodified
/// `CrewsBridge`/`WorkbenchShell` inside the mounted app itself reads --
/// there is no per-file seam for that (unlike the narrow bridge-only
/// oracle BUILD 56 gave its own OS-assigned port; a widget-mounted real
/// backend has no such option, since the app's own default bridge
/// construction reads the process environment directly). Confirmed by
/// reproduction: `crew_workspace_mounted_production_test.dart` shares
/// this exact constraint, and at `flutter test`'s default concurrency
/// the two raced for the port (`Address already in use`). An OS
/// advisory file lock, held only around each file's own backend
/// lifetime, serializes JUST these mutually-incompatible files against
/// each other -- never the rest of the suite, which stays fully
/// parallel. The SAME lock file path as that file's own copy of this
/// helper -- they must contend for literally the same lock.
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
    // Best-effort -- the turn/process may already be gone.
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
  // START 106: preseeds the durable queue itself, in the exact wire shape
  // ui_session_summary() actually returns (unlike queue_held, this field
  // DOES survive that boundary) -- the real "production persistence
  // shape" a keyed item held before anything failed would already be in.
  List<Map<String, dynamic>> queuedPrompts = const [],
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
      'queued_prompts': queuedPrompts,
      'user_created': true,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }),
  );
}

Map<String, dynamic> keyedQueuedPromptJson({
  required String prompt,
  required String handoffAdmissionKey,
  required String relayForwardSourceSessionId,
  required String relayForwardKey,
}) {
  return {
    'prompt': prompt,
    'attachments': <String>[],
    'model': 'Default',
    'effort': 'Default',
    'handoff_admission_key': handoffAdmissionKey,
    'relay_forward_source_session_id': relayForwardSourceSessionId,
    'relay_forward_key': relayForwardKey,
  };
}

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

Map<String, dynamic> tabJson(
  String sessionId,
  String title,
  String cwd, {
  // The real production persistence boundary for a hold saved BEFORE
  // anything is queued: `_saveWorkspaceStateNow()` -> `heldQueueSessionIds`
  // -> `CrewsBridge.saveWorkspaceState()` -> `ui_normalize_workspace_tabs()`
  // -> `CrewsWorkspaceTab.fromJson()` -> the boot-restore loop's own
  // `tab.queueHeld` check (main.dart), now restored independently of
  // `tab.queuedPrompts` (START 102). Never a session-file substitute.
  bool queueHeld = false,
}) {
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
    'queue_held': queueHeld,
  };
}

/// The forward icon only mounts inside its message bubble's hover row
/// (`Visibility(visible: _hovering || _justCopied, ...)`) -- a real
/// person sees it by hovering the reply. A programmatic tap at its
/// geometric center before that hover ever happens hits an unmounted
/// subtree. This moves a real mouse pointer over the reply text first.
Future<void> hoverOver(WidgetTester tester, Finder finder) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(gesture.removePointer);
  await gesture.addPointer(location: tester.getCenter(finder));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Map<String, dynamic> readSession(String sessDir, String id) {
  return jsonDecode(File('$sessDir/$id.json').readAsStringSync())
      as Map<String, dynamic>;
}

void main() {
  final port = isolatedPort();
  final home = (Platform.environment['HOME'] ?? '').trim();
  final configDir = (Platform.environment['CREWS_CONFIG_DIR'] ?? '').trim();
  final sessDir = '$configDir/sessions';
  Process? backend;
  late File fakeClaudeScript;
  late RandomAccessFile backendPortLock;
  HttpOverrides? previousOverrides;

  Future<Process> startBackend() async {
    final p = await Process.start('python3', [
      '$repoRoot/crews_server.py',
    ], workingDirectory: repoRoot);
    unawaited(p.exitCode);
    await waitForHealth(port);
    return p;
  }

  Future<void> killBackend(Process p) async {
    p.kill();
    try {
      await p.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      p.kill(ProcessSignal.sigkill);
      await p.exitCode;
    }
  }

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
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    Directory(sessDir).createSync(recursive: true);
    fakeClaudeScript = await writeBlockingClaudeBinary(home);
    backend = await startBackend();
    expect(File(crewsBridgeTokenPath()).existsSync(), isTrue);
  });

  tearDownAll(() async {
    final current = backend;
    if (current != null) await killBackend(current);
    if (fakeClaudeScript.existsSync()) fakeClaudeScript.deleteSync();
    HttpOverrides.global = previousOverrides;
    await backendPortLock.unlock();
    await backendPortLock.close();
  });

  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Wider than the usual 1500x800 crew-workspace fixture: this file's
    // scenarios (a stopped/cancelled busy-hold turn showing an
    // "unanswered" banner) render more vertical content per pane than
    // the ordinary mounted-production oracle does, and this file is not
    // testing that banner's own layout -- avoid its narrow-width overflow
    // class entirely rather than fighting it.
    binding.platformDispatcher.views.first.physicalSize = const Size(
      2400,
      1000,
    );
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
    addTearDown(binding.platformDispatcher.views.first.resetPhysicalSize);
    addTearDown(binding.platformDispatcher.views.first.resetDevicePixelRatio);
    HttpOverrides.global = null;
    // Unlike crew_workspace_mounted_production_test.dart's per-test wipe,
    // this file's two testWidgets bodies deliberately SHARE session/config
    // disk state across the whole file -- the second body's "fresh
    // production state from disk" requirement depends on it.
  });

  void writeConfig({
    required List<(String, String, String)> tabs,
    required String activeProjectRoot,
    Set<String> heldSessionIds = const {},
  }) {
    UiBootState().write(
      scope: 'project',
      projectRoot: activeProjectRoot,
      sidebarCollapsed: false,
    );
    File('$configDir/config.json').writeAsStringSync(
      jsonEncode({
        'workspace_tabs': [
          for (final t in tabs)
            tabJson(t.$1, t.$2, t.$3, queueHeld: heldSessionIds.contains(t.$1)),
        ],
        'active_workspace_index': 0,
        // relay_send_mode: 'auto' is required for the forward button to
        // actually SEND through _sendRelayForwardNow()/deliverPreparedHandoff()
        // -- the default 'confirm' mode only stages the text into the
        // partner's composer for review and marks forwarded immediately
        // without ever reaching _sendPromptToSession() at all, which
        // would prove nothing about this build's delivery-outcome fix.
        'display_preferences': {
          'relay_layout': 'sideBySide',
          'relay_send_mode': 'auto',
        },
        'cwd': activeProjectRoot,
        'recent_projects': [activeProjectRoot],
        'onboarding_version': 1,
        'projects_home': Directory(activeProjectRoot).parent.path,
        'projects': {
          activeProjectRoot: {
            'root': activeProjectRoot,
            'name': 'Relay drain test project',
            'updated_at': DateTime.now().toIso8601String(),
          },
        },
      }),
    );
  }

  testWidgets(
    '1. busy target queues durably, unforwarded, then a real idle drain '
    'admits exactly once and marks the source exactly once',
    (tester) async {
      final projectDir = Directory.systemTemp.createTempSync(
        'crews-relay-drain-project-',
      );
      addTearDown(() {
        if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
      });
      final projectRoot = projectDir.path;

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
        turns: [
          completedReplyTurn(
            'builder-turn-1',
            'Complete 1\n\nTo Architect:\ndone, please review\n',
          ),
        ],
      );
      writeConfig(
        tabs: [
          ('architect-1', 'Architect', projectRoot),
          ('builder-1', 'Builder', projectRoot),
        ],
        activeProjectRoot: projectRoot,
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-1'),
      );
      final builderPane = find.byKey(const ValueKey('relay-pane-builder-1'));
      expect(architectPane, findsOneWidget);
      expect(builderPane, findsOneWidget);

      // Make the Architect (the forward target) genuinely busy: a real
      // send through its own composer, using the blocking fixture, so
      // _isSessionBusy(architect.id) is really true, not simulated.
      await tester.enterText(
        find.descendant(of: architectPane, matching: find.byType(TextField)),
        'hold this session busy',
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(
        find.descendant(of: architectPane, matching: find.byTooltip('Send')),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 2));

      // Now forward Builder's real reply -- the target is busy, so this
      // must land durably in the queue, not reach the backend at all.
      await hoverOver(
        tester,
        find.descendant(
          of: builderPane,
          matching: find.textContaining('done, please review'),
        ),
      );
      await tester.tap(
        find.descendant(
          of: builderPane,
          matching: find.byKey(const ValueKey('agent-bubble-forward')),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 2));

      final architectAfterQueue = readSession(sessDir, 'architect-1');
      final queuedAfter =
          (architectAfterQueue['queued_prompts'] as List<dynamic>?) ?? const [];
      expect(
        queuedAfter,
        hasLength(1),
        reason: 'exactly one durable pending item, no duplicate',
      );
      final queuedItem = queuedAfter.single as Map<String, dynamic>;
      final admissionKey = (queuedItem['handoff_admission_key'] ?? '')
          .toString();
      expect(admissionKey, isNotEmpty);
      expect(
        (queuedItem['relay_forward_source_session_id'] ?? '').toString(),
        'builder-1',
      );
      expect((queuedItem['relay_forward_key'] ?? '').toString(), isNotEmpty);
      final architectTurnsBefore =
          architectAfterQueue['turns'] as List<dynamic>;
      expect(
        architectTurnsBefore.any(
          (t) => (t as Map)['handoff_admission_key'] == admissionKey,
        ),
        isFalse,
        reason: 'a busy client-side queue never reaches the backend at all',
      );
      final builderAfterQueue = readSession(sessDir, 'builder-1');
      expect(
        (builderAfterQueue['relay_last_forwarded_key'] ?? '').toString(),
        isEmpty,
        reason: 'not forwarded while the delivery is still pending',
      );

      // Make the target idle: end the busy-hold turn. The real
      // finally-block drain (_drainQueueForSession) fires automatically;
      // the 2-second periodic active-turns poll is a backup path -- give
      // it a full cycle of margin too.
      await tester.runAsync(() => stopSession(port, 'architect-1'));
      await pumpForAWhile(tester, total: const Duration(seconds: 8));

      final architectAfterDrain = readSession(sessDir, 'architect-1');
      expect(
        architectAfterDrain['queued_prompts'] as List<dynamic>,
        isEmpty,
        reason: 'the item is removed only once actually admitted',
      );
      final architectTurnsAfter = architectAfterDrain['turns'] as List<dynamic>;
      final keyedTurns = architectTurnsAfter
          .whereType<Map>()
          .where((t) => t['handoff_admission_key'] == admissionKey)
          .toList();
      expect(
        keyedTurns,
        hasLength(1),
        reason: 'exactly one admitted turn for this key, never a duplicate',
      );
      final builderAfterDrain = readSession(sessDir, 'builder-1');
      expect(
        (builderAfterDrain['relay_last_forwarded_key'] ?? '').toString(),
        (queuedItem['relay_forward_key'] ?? '').toString(),
        reason: 'the original source reply is marked forwarded exactly once',
      );
    },
  );

  // START 101 correction (Architect return, 2026-09-17): the prior
  // version of this pair killed the whole real backend PROCESS to
  // simulate "a transport failure after a real admission" -- but that
  // outage also removed the only server able to service the follow-up
  // `/session/queue` durability write, so the pair could never prove
  // both "failed" and "durably persisted" at once (see COMPLETED 100).
  // This single test instead makes the AGENT fail (a fake `claude` that
  // initializes then exits nonzero) while the real backend PROCESS
  // stays alive throughout -- a real agent/backend error, never a
  // killed transport -- so the same real backend can freshly admit the
  // keyed turn, emit its own real `error` event, AND still durably
  // persist the resulting pending queue item. No backend restart is
  // needed either, since the failing turn is genuinely terminal (not
  // left blocked/killed) before the widget tree is disposed.
  testWidgets(
    '2. a real fresh admission followed by a real agent failure leaves '
    'exactly one durable, unforwarded queue item while the backend stays '
    'alive, then releasing the real hold on a freshly mounted instance '
    'drains it to the backend\'s already-admitted confirmation and marks '
    'the source exactly once',
    (tester) async {
      final projectDir = Directory.systemTemp.createTempSync(
        'crews-relay-drain-project-',
      );
      addTearDown(() {
        if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
      });
      final projectRoot = projectDir.path;

      writeSessionFile(
        sessDir,
        id: 'architect-2',
        relayRole: 'architect',
        relayPartnerSessionId: 'builder-2',
        projectRoot: projectRoot,
      );
      writeSessionFile(
        sessDir,
        id: 'builder-2',
        relayRole: 'builder',
        relayPartnerSessionId: 'architect-2',
        projectRoot: projectRoot,
        turns: [
          completedReplyTurn(
            'builder-turn-2',
            'Complete 1\n\nTo Architect:\ndone, please review\n',
          ),
        ],
      );
      writeConfig(
        tabs: [
          ('architect-2', 'Architect', projectRoot),
          ('builder-2', 'Builder', projectRoot),
        ],
        activeProjectRoot: projectRoot,
        // The real production hold, preseeded BEFORE anything is queued --
        // this is what keeps the normal finally-block auto-drain from
        // consuming the evidence the instant the failure is persisted.
        // The workspace tab is the real persistence boundary for this
        // (_saveWorkspaceStateNow -> heldQueueSessionIds ->
        // CrewsBridge.saveWorkspaceState -> ui_normalize_workspace_tabs ->
        // CrewsWorkspaceTab.fromJson -> the boot-restore loop's own
        // tab.queueHeld check, now restored independently of
        // tab.queuedPrompts being empty, START 102).
        heldSessionIds: const {'architect-2'},
      );

      // Phase 1: the agent fails. The backend admits the keyed turn for
      // real, launches this fixture, observes its nonzero exit, and
      // emits a real `{"type":"error",...}` event -- never a killed
      // transport.
      fakeClaudeScript = await writeFailingClaudeBinary(home);

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final builderPane = find.byKey(const ValueKey('relay-pane-builder-2'));
      expect(
        find.byKey(const ValueKey('relay-pane-architect-2')),
        findsOneWidget,
      );
      expect(builderPane, findsOneWidget);

      // The target is genuinely idle -- forward directly, no busy setup.
      await hoverOver(
        tester,
        find.descendant(
          of: builderPane,
          matching: find.textContaining('done, please review'),
        ),
      );
      await tester.tap(
        find.descendant(
          of: builderPane,
          matching: find.byKey(const ValueKey('agent-bubble-forward')),
        ),
      );
      // The agent fixture exits almost immediately; give the real
      // admit-launch-fail-persist round trip a real margin.
      await pumpForAWhile(tester, total: const Duration(seconds: 4));

      // A real fresh admission happened -- confirmed on disk.
      final architectAfterFailure = readSession(sessDir, 'architect-2');
      final admittedTurns = (architectAfterFailure['turns'] as List<dynamic>)
          .whereType<Map>()
          .where(
            (t) => (t['handoff_admission_key'] ?? '').toString().isNotEmpty,
          )
          .toList();
      expect(
        admittedTurns,
        hasLength(1),
        reason: 'a real fresh admission happened before the agent failure',
      );
      final admissionKey = admittedTurns.single['handoff_admission_key']
          .toString();

      // Retained from START 100: a keyed admission alone, without a
      // confirmed terminal signal, must never be treated as delivered.
      // Here the terminal signal IS a real error (not a dropped stream),
      // so this also proves the missing-terminal guard's OTHER branch:
      // the admitted turn's own recorded status is not a silent success.
      final admittedTurnStatus = (admittedTurns.single['status'] ?? '')
          .toString();
      expect(
        admittedTurnStatus,
        isNot('completed'),
        reason:
            'the missing-terminal guard treats an admission without a '
            'confirmed completion as failed, never as delivered',
      );

      // Exactly one durable queue item, carrying the SAME admission key
      // and the original source identity -- and the backend is still
      // alive, so this queue write is genuinely durable, not merely
      // in-memory.
      final queueAfterFailure =
          architectAfterFailure['queued_prompts'] as List<dynamic>;
      expect(
        queueAfterFailure,
        hasLength(1),
        reason:
            'the pending item survives a real agent failure after a real '
            'admission -- never silently dropped, never duplicated',
      );
      final queuedItem = queueAfterFailure.single as Map<String, dynamic>;
      expect(
        (queuedItem['handoff_admission_key'] ?? '').toString(),
        admissionKey,
        reason: 'the SAME admission key, never a fresh one',
      );
      final forwardKey = (queuedItem['relay_forward_key'] ?? '').toString();
      expect(forwardKey, isNotEmpty);
      expect(
        (queuedItem['relay_forward_source_session_id'] ?? '').toString(),
        'builder-2',
      );
      final builderAfterFailure = readSession(sessDir, 'builder-2');
      expect(
        (builderAfterFailure['relay_last_forwarded_key'] ?? '').toString(),
        isNot(forwardKey),
        reason: 'never marked forwarded on the strength of a failed attempt',
      );

      // Explicitly dispose the first widget tree. The failing turn is
      // fully terminal (the agent process already exited, the backend
      // already closed that stream cleanly) before this happens, so --
      // unlike START 100's kill-mid-turn design -- there is no live
      // turn or backend process spanning the disposal.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpForAWhile(tester, total: const Duration(seconds: 1));

      // Phase 2: rewrite the fixture to succeed (defensive -- the retry
      // below is expected to receive the backend's existing
      // already_admitted duplicate for the SAME key without launching
      // the agent again, but the brief calls for restoring success
      // behavior regardless).
      fakeClaudeScript = await writeBlockingClaudeBinary(home);

      // Mount a fresh CrewsApp from the same isolated disk,
      // in the same test case -- no backend restart needed, since the
      // real backend process was never killed this round.
      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final freshArchitectPane = find.byKey(
        const ValueKey('relay-pane-architect-2'),
      );
      expect(
        freshArchitectPane,
        findsOneWidget,
        reason: 'the fresh instance restores the same real Relay pair',
      );

      // Still durable, still held, still unforwarded, still the same
      // key -- the fresh instance's own boot has not drained anything
      // (the real hold, restored from the workspace tab's own
      // queue_held field, is still in effect).
      final architectStillPending = readSession(sessDir, 'architect-2');
      final stillQueued =
          architectStillPending['queued_prompts'] as List<dynamic>;
      expect(stillQueued, hasLength(1));
      expect(
        (stillQueued.single as Map)['handoff_admission_key'].toString(),
        admissionKey,
      );

      // Release the real hold via the real queue dialog's own toggle --
      // never a private test substitute. This is the same
      // `onHeldChanged(false)` path a person clicking "Holding" ->
      // "Sends when this turn ends" would take, and it triggers the
      // ordinary production drain (_drainQueueFor) immediately.
      await tester.tap(
        find.descendant(
          of: freshArchitectPane,
          matching: find.byTooltip('Queued messages (1)'),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('queue-hold-toggle')));
      await pumpForAWhile(tester, total: const Duration(seconds: 4));

      final architectFinal = readSession(sessDir, 'architect-2');
      expect(
        architectFinal['queued_prompts'] as List<dynamic>,
        isEmpty,
        reason: 'the real drain removes the item once truly admitted',
      );
      final keyedTurnsFinal = (architectFinal['turns'] as List<dynamic>)
          .whereType<Map>()
          .where((t) => t['handoff_admission_key'] == admissionKey)
          .toList();
      expect(
        keyedTurnsFinal,
        hasLength(1),
        reason:
            'the retry receives the backend\'s existing already_admitted '
            'confirmation for the SAME turn -- never a second one',
      );
      final builderFinal = readSession(sessDir, 'builder-2');
      expect(
        (builderFinal['relay_last_forwarded_key'] ?? '').toString(),
        forwardKey,
        reason: 'the original source reply is marked forwarded, exactly once',
      );
    },
  );

  // START 106: a manual Send now on a keyed Relay item was reporting
  // "That did not send" IMMEDIATELY, from a synchronous before/after
  // queue-length comparison -- the real removal only happens once
  // _dispatchRelayQueuedPrompt's own await resolves, well after that
  // comparison already ran. This proves the corrected path: a plain
  // "sending" status while the real transport is genuinely unresolved,
  // and a failure status only once a real terminal error has actually
  // happened -- using a sentinel-gated fake agent (never a sleep) so the
  // mid-flight assertion is guaranteed to run inside the real open window.
  testWidgets(
    '4. a manual Send now on a keyed Relay item shows a truthful sending '
    'status while the real transport is unresolved, then reports failure '
    'only after a real terminal error, leaving the item durably queued '
    'with its identity intact',
    (tester) async {
      final projectDir = Directory.systemTemp.createTempSync(
        'crews-relay-drain-project-',
      );
      addTearDown(() {
        if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
      });
      final projectRoot = projectDir.path;
      final sentinelPath = '$home/send-now-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });

      const admissionKey = 'admission-key-4';
      const forwardKey = 'forward-key-4';

      writeSessionFile(
        sessDir,
        id: 'architect-4',
        relayRole: 'architect',
        relayPartnerSessionId: 'builder-4',
        projectRoot: projectRoot,
        // The durable queue already holds exactly the keyed item this
        // round's Send now correction must handle -- preseeded through
        // the real production persistence shape, never created via a
        // live forward in this test.
        queuedPrompts: [
          keyedQueuedPromptJson(
            prompt: 'Keyed hand-off content',
            handoffAdmissionKey: admissionKey,
            relayForwardSourceSessionId: 'builder-4',
            relayForwardKey: forwardKey,
          ),
        ],
      );
      writeSessionFile(
        sessDir,
        id: 'builder-4',
        relayRole: 'builder',
        relayPartnerSessionId: 'architect-4',
        projectRoot: projectRoot,
        turns: [
          completedReplyTurn(
            'builder-turn-4',
            'Complete 1\n\nTo Architect:\ndone, please review\n',
          ),
        ],
      );
      writeConfig(
        tabs: [
          ('architect-4', 'Architect', projectRoot),
          ('builder-4', 'Builder', projectRoot),
        ],
        activeProjectRoot: projectRoot,
        // The real hold, so boot cannot auto-drain this preseeded item
        // before the test ever presses Send now.
        heldSessionIds: const {'architect-4'},
      );

      fakeClaudeScript = await writeSentinelGatedFailingClaudeBinary(
        home,
        sentinelPath,
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-4'),
      );
      expect(architectPane, findsOneWidget);

      // Open the real queue dialog, then tap the real Send now control --
      // exactly the manual path _fireQueuedPromptNowFor() serves.
      await tester.tap(
        find.descendant(
          of: architectPane,
          matching: find.byTooltip('Queued messages (1)'),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('queue-send-now')));
      await pumpForAWhile(tester, total: const Duration(seconds: 2));

      // The real transport is genuinely unresolved right now (the fake
      // agent is blocked on the sentinel) -- the visible status must say
      // so plainly, never a premature failure, and the durable item must
      // still be exactly where it was.
      expect(find.text('Sending queued Relay hand-off...'), findsOneWidget);
      expect(find.textContaining('did not send'), findsNothing);
      final architectWhileSending = readSession(sessDir, 'architect-4');
      final queuedWhileSending =
          architectWhileSending['queued_prompts'] as List<dynamic>;
      expect(
        queuedWhileSending,
        hasLength(1),
        reason: 'the item stays queued while the transport is unresolved',
      );
      expect(
        (queuedWhileSending.single as Map)['handoff_admission_key'],
        admissionKey,
      );

      // Release the sentinel: the fake agent exits nonzero, the real
      // backend emits its real terminal error, and only THAT resolves
      // the awaited outcome.
      File(sentinelPath).createSync(recursive: true);
      await pumpForAWhile(tester, total: const Duration(seconds: 4));

      expect(find.text('That did not send. It stays queued.'), findsOneWidget);
      expect(
        find.text('Sending queued Relay hand-off...'),
        findsNothing,
        reason: 'the sending status does not linger after a real failure',
      );

      // Durable identity proof: the same admission key and source-forward
      // identity, still queued, source still not marked forwarded.
      final architectAfterFailure = readSession(sessDir, 'architect-4');
      final queuedAfterFailure =
          architectAfterFailure['queued_prompts'] as List<dynamic>;
      expect(queuedAfterFailure, hasLength(1));
      final queuedItem = queuedAfterFailure.single as Map<String, dynamic>;
      expect(queuedItem['handoff_admission_key'], admissionKey);
      expect(queuedItem['relay_forward_source_session_id'], 'builder-4');
      expect(queuedItem['relay_forward_key'], forwardKey);
      final builderAfterFailure = readSession(sessDir, 'builder-4');
      expect(
        (builderAfterFailure['relay_last_forwarded_key'] ?? '').toString(),
        isNot(forwardKey),
        reason: 'never marked forwarded on the strength of a failed attempt',
      );
    },
  );

  // START 107: `_sendPromptToSession`'s ordinary 'Streaming' status was
  // suppressed for EVERY keyed drain attempt (auto or manual), not just
  // the manual Send now caller that actually sets its own replacement
  // status -- an automatic drain set no status of its own, so this left
  // stale, unrelated status on screen while a real turn was genuinely
  // running in the background. This proves the automatic drain path
  // (real Hold-release, never Send now) still shows the ordinary
  // 'Streaming' status while its real transport is unresolved, and never
  // shows the manual-only "Sending queued Relay hand-off..." text.
  testWidgets('5. releasing the real Hold on a keyed Relay item drives the '
      'automatic drain path, which keeps the ordinary Streaming status '
      'while the real transport is unresolved and never shows the '
      'manual-only sending status', (tester) async {
    final projectDir = Directory.systemTemp.createTempSync(
      'crews-relay-drain-project-',
    );
    addTearDown(() {
      if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
    });
    final projectRoot = projectDir.path;
    final sentinelPath = '$home/hold-release.sentinel';
    addTearDown(() {
      final sentinel = File(sentinelPath);
      if (sentinel.existsSync()) sentinel.deleteSync();
    });

    const admissionKey = 'admission-key-5';
    const forwardKey = 'forward-key-5';

    writeSessionFile(
      sessDir,
      id: 'architect-5',
      relayRole: 'architect',
      relayPartnerSessionId: 'builder-5',
      projectRoot: projectRoot,
      queuedPrompts: [
        keyedQueuedPromptJson(
          prompt: 'Keyed hand-off content',
          handoffAdmissionKey: admissionKey,
          relayForwardSourceSessionId: 'builder-5',
          relayForwardKey: forwardKey,
        ),
      ],
    );
    writeSessionFile(
      sessDir,
      id: 'builder-5',
      relayRole: 'builder',
      relayPartnerSessionId: 'architect-5',
      projectRoot: projectRoot,
      turns: [
        completedReplyTurn(
          'builder-turn-5',
          'Complete 1\n\nTo Architect:\ndone, please review\n',
        ),
      ],
    );
    writeConfig(
      tabs: [
        ('architect-5', 'Architect', projectRoot),
        ('builder-5', 'Builder', projectRoot),
      ],
      activeProjectRoot: projectRoot,
      heldSessionIds: const {'architect-5'},
    );

    fakeClaudeScript = await writeSentinelGatedFailingClaudeBinary(
      home,
      sentinelPath,
    );

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));

    final architectPane = find.byKey(const ValueKey('relay-pane-architect-5'));
    expect(architectPane, findsOneWidget);

    // Open the real queue dialog, then release the real Hold toggle --
    // this is `onHeldChanged(false)` -> the ordinary automatic
    // `_drainQueueFor()` path, never Send now.
    await tester.tap(
      find.descendant(
        of: architectPane,
        matching: find.byTooltip('Queued messages (1)'),
      ),
    );
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('queue-hold-toggle')));
    await pumpForAWhile(tester, total: const Duration(seconds: 2));

    // The real transport is genuinely unresolved (the fake agent is
    // blocked on the sentinel) -- the automatic path must show the
    // ordinary Streaming status, never the manual-only text, and the
    // durable item must still be exactly where it was.
    expect(find.text('Streaming'), findsOneWidget);
    expect(
      find.text('Sending queued Relay hand-off...'),
      findsNothing,
      reason: 'that status belongs only to the manual Send now caller',
    );
    final architectWhileSending = readSession(sessDir, 'architect-5');
    final queuedWhileSending =
        architectWhileSending['queued_prompts'] as List<dynamic>;
    expect(queuedWhileSending, hasLength(1));
    expect(
      (queuedWhileSending.single as Map)['handoff_admission_key'],
      admissionKey,
    );

    // Release the sentinel: the fake agent exits nonzero, the real
    // backend emits its real terminal error.
    File(sentinelPath).createSync(recursive: true);
    await pumpForAWhile(tester, total: const Duration(seconds: 4));

    final architectAfterFailure = readSession(sessDir, 'architect-5');
    final queuedAfterFailure =
        architectAfterFailure['queued_prompts'] as List<dynamic>;
    expect(
      queuedAfterFailure,
      hasLength(1),
      reason: 'the item survives a real failure on the automatic path too',
    );
    final queuedItem = queuedAfterFailure.single as Map<String, dynamic>;
    expect(queuedItem['handoff_admission_key'], admissionKey);
    expect(queuedItem['relay_forward_source_session_id'], 'builder-5');
    expect(queuedItem['relay_forward_key'], forwardKey);
    final builderAfterFailure = readSession(sessDir, 'builder-5');
    expect(
      (builderAfterFailure['relay_last_forwarded_key'] ?? '').toString(),
      isNot(forwardKey),
      reason: 'never marked forwarded on the strength of a failed attempt',
    );
  });

  // START 108: manual Send now's successful-admission status ("Sent that
  // one.") was applied AFTER the next queued item's own drain had already
  // started, so if that next item genuinely began a new turn, its real
  // 'Streaming' status was overwritten by the completed first item's
  // stale success text. This proves the corrected ordering with a real
  // two-item unheld queue: a keyed head that succeeds immediately, then
  // an ordinary item whose own real turn is genuinely still open (gated
  // on a Scratch-owned sentinel, never a sleep) when the assertions run.
  testWidgets(
    '6. a successful manual Send now on a keyed head does not hide the '
    'next unheld item\'s own real Streaming status once it genuinely '
    'starts a new turn',
    (tester) async {
      final projectDir = Directory.systemTemp.createTempSync(
        'crews-relay-drain-project-',
      );
      addTearDown(() {
        if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
      });
      final projectRoot = projectDir.path;
      final sentinelPath = '$home/second-item-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });

      const admissionKey = 'admission-key-6';
      const forwardKey = 'forward-key-6';
      const secondItemMarker = 'hold this session busy';

      writeSessionFile(
        sessDir,
        id: 'architect-6',
        relayRole: 'architect',
        relayPartnerSessionId: 'builder-6',
        projectRoot: projectRoot,
        // Unheld, on purpose: the keyed head's own successful admission
        // must trigger the ordinary automatic drain of the item behind
        // it, which is exactly the sequencing this round corrects.
        queuedPrompts: [
          keyedQueuedPromptJson(
            prompt: 'Keyed hand-off content',
            handoffAdmissionKey: admissionKey,
            relayForwardSourceSessionId: 'builder-6',
            relayForwardKey: forwardKey,
          ),
          {
            'prompt': secondItemMarker,
            'attachments': <String>[],
            'model': 'Default',
            'effort': 'Default',
          },
        ],
      );
      writeSessionFile(
        sessDir,
        id: 'builder-6',
        relayRole: 'builder',
        relayPartnerSessionId: 'architect-6',
        projectRoot: projectRoot,
        turns: [
          completedReplyTurn(
            'builder-turn-6',
            'Complete 1\n\nTo Architect:\ndone, please review\n',
          ),
        ],
      );
      writeConfig(
        tabs: [
          ('architect-6', 'Architect', projectRoot),
          ('builder-6', 'Builder', projectRoot),
        ],
        activeProjectRoot: projectRoot,
      );

      // Prompt-dependent: the keyed head's own prompt never contains
      // secondItemMarker, so it succeeds immediately; only the second,
      // ordinary item's prompt matches and gates on the sentinel.
      fakeClaudeScript = await writeSentinelGatedSucceedingClaudeBinary(
        home,
        sentinelPath,
        blockingMarkers: const [secondItemMarker],
      );

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-6'),
      );
      expect(architectPane, findsOneWidget);

      // Confirm both items are present before any interaction.
      final architectBeforeSend = readSession(sessDir, 'architect-6');
      expect(
        architectBeforeSend['queued_prompts'] as List<dynamic>,
        hasLength(2),
      );

      await tester.tap(
        find.descendant(
          of: architectPane,
          matching: find.byTooltip('Queued messages (2)'),
        ),
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('queue-send-now')));
      await pumpForAWhile(tester, total: const Duration(seconds: 4));

      // The keyed head was admitted exactly once and marked forwarded
      // exactly once.
      final architectMidFlight = readSession(sessDir, 'architect-6');
      final keyedTurns = (architectMidFlight['turns'] as List<dynamic>)
          .whereType<Map>()
          .where((t) => t['handoff_admission_key'] == admissionKey)
          .toList();
      expect(keyedTurns, hasLength(1));
      final builderMidFlight = readSession(sessDir, 'builder-6');
      expect(
        (builderMidFlight['relay_last_forwarded_key'] ?? '').toString(),
        forwardKey,
      );

      // The second, ordinary item has genuinely started exactly once --
      // its own turn is already durably persisted (admission-time save,
      // same as a keyed turn) while it is still blocked on the sentinel.
      final secondTurns = (architectMidFlight['turns'] as List<dynamic>)
          .whereType<Map>()
          .where(
            (t) => (t['prompt'] ?? '').toString().contains(secondItemMarker),
          )
          .toList();
      expect(secondTurns, hasLength(1));

      // No queued item was duplicated -- both are gone from the queue
      // (the keyed head via confirmed admitted removal, the ordinary
      // item via its own dispatch's existing pop-before-send).
      expect(architectMidFlight['queued_prompts'] as List<dynamic>, isEmpty);

      // The genuinely active second turn's own real status is visible,
      // never hidden behind the completed first item's stale success
      // text.
      expect(find.text('Streaming'), findsOneWidget);
      expect(find.text('Sent that one.'), findsNothing);

      // Release the sentinel and finish cleanly.
      File(sentinelPath).createSync(recursive: true);
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
    },
  );
}
