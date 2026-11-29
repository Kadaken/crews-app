// BUILD 59: crew autopilot controls (Start/Pause, Auto/Manual, working
// lights, the 12-second handoff flash, truthful status, Close) wired
// into the real single-window crew workspace, using the already-accepted
// RelayTransport/evaluateRelayAutopilotTransition/RelayKeepAwakeController
// exactly as they were built and proven elsewhere in this repo. This
// oracle mounts the real CrewsApp and a real isolated backend
// -- only the platform keep-awake inhibitor is faked (via main.dart's own
// debugCrewKeepAwakeInhibitorOverride test seam), never the crew UI, the
// parser, the transport decision, or exact-session routing.
import 'dart:async' show Completer, TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:crews_app/project_preview.dart';
import 'package:crews_app/relay_keep_awake.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Colors copied exactly from crew_workspace.dart's own (library-private)
// palette -- Dart can't reach across a leading-underscore name from a
// different file, so these are duplicated, not reinvented, the same
// justification that file's own top gives for copying main.dart's.
const Color _muted = Color(0xFF8190A5);
const Color _accent = Color(0xFF27D7F2); // Architect, non-flashing/working
const Color _green = Color(0xFF33FF44); // Builder working, OR either flashing

Color _lightColor(WidgetTester tester, String label) {
  final container = tester.widget<Container>(
    find.byKey(ValueKey('crew-light-$label')),
  );
  return (container.decoration! as BoxDecoration).color!;
}

String get repoRoot {
  final cwd = Directory.current.path;
  return cwd.endsWith('/app') ? cwd.substring(0, cwd.length - 4) : cwd;
}

/// Embeds a per-call control instruction directly in a real prompt's own
/// text, for [writeHandoffClaudeBinary]'s fixture to read back off its own
/// stdin -- the ROBUST alternative to guessing which real, independently-
/// scheduled OS process is "the Nth invocation" (tried first; abandoned
/// after it proved to race unpredictably against this repo's own real
/// active-turn polling and queueing, sometimes ending a turn early for
/// reasons neither this test file nor the backend's own turn/stall logic
/// could explain). Content, never order, is what a real request already
/// carries reliably -- so control travels inside it.
String _controlledMessage(
  String message, {
  String? sentinel,
  int? round,
  // Nullable and only included when explicitly given, unlike a plain
  // `bool = false` default -- a marked call must be able to explicitly
  // say "error: false" to override a binary whose OWN unmarked default
  // is true (see test 10 phase B, where the source's own marked turn
  // must succeed while every unmarked one fails).
  bool? error,
}) {
  final control = <String, Object?>{
    'sentinel': ?sentinel,
    'round': ?round,
    'error': ?error,
  };
  return '$message\n[[CREWS_TEST_CONTROL:${jsonEncode(control)}]]';
}

/// A fake `claude` binary that reads the real prompt off its own stdin
/// (the same requirement crew_fold_state_preservation_test.dart's own
/// fixture root-caused: a child that never reads it is killed by the
/// parent's own turn watchdog) and answers with one real, well-formed
/// Relay handoff -- `Start 1` addressed to the partner role -- so
/// parseRelayReply/evaluateRelayAutopilotTransition see a genuine
/// deliverable reply, never a hand-built ParsedRelayReply.
///
/// When the real incoming prompt carries an `[[CREWS_TEST_CONTROL:{...}]]`
/// marker (written by [_controlledMessage]), that marker's own `sentinel`/
/// `round`/`error` fields override this call's defaults for THIS one real
/// invocation only -- letting a test control several independently-timed
/// real turns from the SAME shared binary, keyed by what the caller
/// actually asked for, never by launch order.
Future<File> writeHandoffClaudeBinary(
  String home, {
  required String toRole,
  String text = 'do the next thing',
  // A real turn takes real seconds; this fake one would otherwise finish
  // between two 2-second active-turns polls, so the session would never
  // once appear in the bridge's own active set at all -- never a real
  // gap in production, just this fixture completing unrealistically
  // fast. A sentinel wait (never a sleep) is the same real-I/O pattern
  // every other fixture in this repo already uses to control exactly
  // when a turn ends from the test side. This is the DEFAULT for any
  // invocation whose own prompt carries no control marker.
  String? sentinelPath,
  // When set, this is the ENTIRE reply verbatim -- no `Start N\n\nTo
  // Role:` wrapper at all. [text]/[toRole] are ignored. Used to produce a
  // genuinely non-parseable reply: wrapping any string in the real
  // handoff shape (as [text] alone would) makes it a valid handoff
  // regardless of its body content.
  String? rawReply,
  // A turn that ends with an event whose subtype is neither null,
  // "success" nor "completed" makes the real backend raise and mark the
  // turn's own status "error" -- the one genuine way to produce a real
  // turn-error outcome, never a hand-set status field. This is the
  // DEFAULT for any invocation whose own prompt carries no control
  // marker (an unmarked invocation's `error` field always wins, since it
  // has no marker to say otherwise).
  bool endWithBackendError = false,
  // For invocations whose prompt is production-generated (a forwarded
  // handoff), no marker can be embedded. Each rule matches on text the
  // FIXTURE ITSELF put into the earlier reply that became this prompt
  // (`contains`), and overrides that one invocation's reply/sentinel --
  // so a whole real Architect -> Builder -> Architect chain is scripted
  // by content the previous real reply already carried.
  List<({String contains, String? reply, String? sentinel})>? rules,
}) async {
  final dir = Directory('$home/.local/bin')..createSync(recursive: true);
  final script = File('${dir.path}/claude');
  final replyLiteral = jsonEncode(
    rawReply ?? 'Start 1\n\nTo $toRole:\n$text\n',
  );
  final toRoleLiteral = jsonEncode(toRole);
  final textLiteral = jsonEncode(text);
  final rawReplyGivenLiteral = rawReply != null ? 'True' : 'False';
  final sentinelLiteral = jsonEncode(sentinelPath ?? '');
  final endWithBackendErrorLiteral = endWithBackendError ? 'True' : 'False';
  final rulesLiteral =
      'json.loads(${jsonEncode(jsonEncode([
        for (final r in rules ?? const <({String contains, String? reply, String? sentinel})>[]) {'contains': r.contains, 'reply': r.reply, 'sentinel': r.sentinel},
      ]))})';
  script.writeAsStringSync('''#!/usr/bin/env python3
import json
import os
import re
import sys
import time

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

emit({"type": "system", "subtype": "init", "session_id": "fake-claude-session"})

prompt_text = ""
for _ in range(10):
    line = sys.stdin.readline()
    if not line:
        break
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") == "user":
        message = event.get("message") or {}
        content = message.get("content")
        if isinstance(content, str):
            prompt_text = content
        elif isinstance(content, list):
            parts = []
            for block in content:
                if isinstance(block, dict) and isinstance(block.get("text"), str):
                    parts.append(block["text"])
            prompt_text = "\\n".join(parts)
        break

sentinel = $sentinelLiteral
end_with_backend_error = $endWithBackendErrorLiteral
round_number = None

control_match = re.search(r"\\[\\[CREWS_TEST_CONTROL:(\\{.*?\\})\\]\\]", prompt_text)
if control_match:
    try:
        control = json.loads(control_match.group(1))
    except ValueError:
        control = {}
    if "sentinel" in control:
        sentinel = control["sentinel"]
    if "round" in control:
        round_number = control["round"]
    if "error" in control:
        end_with_backend_error = bool(control["error"])

rule_reply = None
if not control_match:
    for rule in $rulesLiteral:
        if rule["contains"] in prompt_text:
            if rule.get("sentinel") is not None:
                sentinel = rule["sentinel"]
            rule_reply = rule.get("reply")
            break

if rule_reply is not None:
    reply = rule_reply
elif $rawReplyGivenLiteral:
    reply = $replyLiteral
elif round_number is not None:
    reply = "Start %s\\n\\nTo %s:\\n%s\\n" % (round_number, $toRoleLiteral, $textLiteral)
else:
    reply = $replyLiteral

emit({
    "type": "stream_event",
    "event": {
        "type": "message_start",
        "message": {"usage": {}},
    },
})

if sentinel:
    while not os.path.exists(sentinel):
        time.sleep(0.05)

emit({
    "type": "stream_event",
    "event": {
        "type": "content_block_delta",
        "index": 0,
        "delta": {"type": "text_delta", "text": reply},
    },
})
if end_with_backend_error:
    emit({
        "type": "result",
        "subtype": "error_during_execution",
        "result": reply,
        "error": "fixture-forced backend error",
        "usage": {},
    })
else:
    emit({
        "type": "result",
        "subtype": "success",
        "result": reply,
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

Future<RandomAccessFile> acquireWidgetBackendPortLock() async {
  final lockFile = File(
    '${Directory.systemTemp.path}/crews-widget-backend-port.lock',
  );
  final raf = lockFile.openSync(mode: FileMode.write);
  await raf.lock(FileLock.blockingExclusive);
  return raf;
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

/// A genuinely detached real send -- see its own call site's comment for
/// why this must never be awaited through `tester.runAsync()`. Real
/// socket I/O, deliberately never awaited by the caller.
Future<void> _postRelaySend(int port, String sessionId, String message) async {
  final client = HttpClient();
  // Dart's own HttpClient default idleTimeout is 15 seconds -- a real
  // turn this test deliberately holds open longer than that (to control
  // exact finish ordering) would otherwise have its OWN connection
  // silently closed as idle, which the backend then reads as this
  // client hanging up and ends the turn early. This is real client
  // behavior a test must account for, never a backend bug to work
  // around by keeping every hold under 15 seconds.
  client.idleTimeout = const Duration(minutes: 5);
  try {
    final token = File(crewsBridgeTokenPath()).readAsStringSync().trim();
    final request = await client.postUrl(
      Uri.parse('http://127.0.0.1:$port/send'),
    );
    request.headers.set('X-Crews-Token', token);
    request.headers.contentType = ContentType.json;
    final body = utf8.encode(
      jsonEncode({'session_id': sessionId, 'message': message}),
    );
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    await response.drain<void>();
  } catch (_) {
    // Best-effort -- the test's own assertions on the resulting session
    // state are the real proof, not this call's own completion.
  } finally {
    client.close(force: true);
  }
}

void writeSessionFile(
  String sessDir, {
  required String id,
  required String relayRole,
  required String relayPartnerSessionId,
  required String projectRoot,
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
      'turns': const [],
      'user_created': true,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }),
  );
}

Future<void> pumpForAWhile(
  WidgetTester tester, {
  Duration total = const Duration(seconds: 3),
  // The real backend backgrounds heavy startup maintenance the first
  // time it sees 2 real seconds of no request at all, any time up to 120
  // real seconds after boot -- unrelated to this build, but a real turn
  // genuinely in flight right when that fires gets marked "interrupted"
  // regardless. `tester.runAsync()` rejects a second, overlapping call,
  // so this keep-busy ping cannot run as its own separate background
  // loop -- it rides this SAME already-open runAsync call instead,
  // firing every 100ms step, well under the server's own 2-second
  // threshold, whenever a caller names the port.
  int? keepServerBusyPort,
}) async {
  // BUILD 58 root cause, reused here: a bare `tester.pump()` (no
  // duration) never advances the FAKE clock a plain `Timer`/
  // `Timer.periodic` created outside this runAsync block lives on --
  // real wall-clock time (via Future.delayed, for genuine I/O like the
  // real backend's HTTP responses) and the widget tree's own fake clock
  // must both be advanced, in lockstep, every step, or any production
  // Timer (this build's own 2-second autopilot poll included) never
  // fires inside a test at all.
  await tester.runAsync(() async {
    const step = Duration(milliseconds: 100);
    var elapsed = Duration.zero;
    HttpClient? pingClient;
    if (keepServerBusyPort != null) pingClient = HttpClient();
    try {
      while (elapsed < total) {
        await Future<void>.delayed(step);
        if (pingClient != null) {
          try {
            final request = await pingClient
                .getUrl(
                  Uri.parse('http://127.0.0.1:$keepServerBusyPort/health'),
                )
                .timeout(const Duration(milliseconds: 500));
            final response = await request.close().timeout(
              const Duration(milliseconds: 500),
            );
            await response.drain<void>().timeout(
              const Duration(milliseconds: 500),
            );
          } catch (_) {
            // Best-effort -- the next step tries again. A bounded timeout
            // here matters more than usual: this ping rides the same
            // runAsync call every other step in this loop needs, so one
            // hung request must never block the whole pump forever.
          }
        }
        await tester.pump(step);
        elapsed += step;
      }
    } finally {
      pingClient?.close(force: true);
    }
  });
}

/// Records every acquire/release call so a test can prove keep-awake was
/// acquired exactly once per run and released on Pause/Close -- never a
/// real systemd-inhibit process.
class FakeCountingInhibitor implements RelayKeepAwakeInhibitor {
  int acquireCalls = 0;
  int releaseCalls = 0;
  final List<_FakeLease> _leases = [];
  // Proves BUILD 59's "late acquisition" requirement: a real acquire()
  // call can still be in flight when Pause/Manual/Close/dispose already
  // ended the run. Set true right before an acquire this test wants to
  // hold back; the deferred call resolves only when
  // completeLateAcquire() is invoked, simulating exactly that race.
  bool deferNextAcquire = false;
  final List<Completer<RelayKeepAwakeAcquireResult>> _pendingAcquires = [];

  @override
  Future<RelayKeepAwakeAcquireResult> acquire({required String reason}) async {
    acquireCalls++;
    final lease = _FakeLease(this);
    _leases.add(lease);
    final result = RelayKeepAwakeAcquired(lease);
    if (deferNextAcquire) {
      deferNextAcquire = false;
      final completer = Completer<RelayKeepAwakeAcquireResult>();
      _pendingAcquires.add(completer);
      return completer.future;
    }
    return result;
  }

  /// Resolves the most recently deferred acquire() call -- called after
  /// the run has already ended, proving the accepted controller releases
  /// a lease that arrives too late instead of adopting it.
  void completeLateAcquire() {
    if (_pendingAcquires.isEmpty) return;
    final completer = _pendingAcquires.removeAt(0);
    completer.complete(RelayKeepAwakeAcquired(_FakeLease(this)));
  }
}

class _FakeLease implements RelayKeepAwakeLease {
  _FakeLease(this._owner);
  final FakeCountingInhibitor _owner;
  final Completer<void> _ended = Completer<void>();

  @override
  Future<void> get ended => _ended.future;

  @override
  Future<void> release() async {
    if (_ended.isCompleted) return;
    _owner.releaseCalls++;
    _ended.complete();
  }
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
    // The real backend backgrounds heavy startup maintenance the first
    // time it sees 2 real seconds of no request at all, any time up to
    // 120 real seconds after boot -- unrelated to this build, but a real
    // turn genuinely in flight right when that one-shot background pass
    // fires gets marked "interrupted" regardless (confirmed: a completed
    // reply this oracle needs was intermittently lost to exactly this).
    // Nothing here is running yet, so letting it fire once, harmlessly,
    // in a real, deliberately idle window BEFORE any test's own real
    // turn starts is what actually makes this deterministic -- not
    // racing it with precise ping timing.
    await Future<void>.delayed(const Duration(seconds: 8));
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
  late FakeCountingInhibitor inhibitor;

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
      'crews-crew-autopilot-project-',
    );
    projectRoot = projectDir.path;
    addTearDown(() {
      if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
    });
    inhibitor = FakeCountingInhibitor();
    debugCrewKeepAwakeInhibitorOverride = inhibitor;
    addTearDown(() => debugCrewKeepAwakeInhibitorOverride = null);
  });

  // The real backend accumulates a cross-test "recent projects" registry
  // across the whole file (it is one long-lived process for every test),
  // including stale entries from earlier tests' already-deleted temp
  // project directories. Once more than one project has ever been touched,
  // a fresh boot can land on "No project selected" instead of auto-opening
  // this test's own project, even though its own cwd/config are correct.
  // Explicitly selecting it, the same way a real owner would, is the fix
  // test 4 already proved for its own reopen step.
  Future<void> openTestProject(WidgetTester tester) async {
    if (find.byKey(const ValueKey('crew-workspace')).evaluate().isNotEmpty) {
      return;
    }
    await tester.tap(find.text('Projects'));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.text('Test Project').first);
    await pumpForAWhile(tester, total: const Duration(seconds: 2));
  }

  // START 127: "all primary statuses at 1500x800 and 100%/140%" is proven
  // at the exact point each real status is showing (never a fabricated
  // status set by hand) -- called right after a real stop/run has already
  // put the crew rail in the state under test. 100% is simply the
  // ambient scale every test already runs at throughout; only 140% needs
  // its own explicit check.
  Future<void> expectNoOverflowAt140Percent(WidgetTester tester) async {
    binding.platformDispatcher.textScaleFactorTestValue = 1.4;
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(
      tester.takeException(),
      isNull,
      reason: 'no overflow at 1500x800, 140% text scale',
    );
    binding.platformDispatcher.clearTextScaleFactorTestValue();
    await pumpForAWhile(tester, total: const Duration(milliseconds: 500));
  }

  void seedPair(String architectId, String builderId) {
    writeSessionFile(
      sessDir,
      id: architectId,
      relayRole: 'architect',
      relayPartnerSessionId: builderId,
      projectRoot: projectRoot,
    );
    writeSessionFile(
      sessDir,
      id: builderId,
      relayRole: 'builder',
      relayPartnerSessionId: architectId,
      projectRoot: projectRoot,
    );
  }

  void writeConfig({required String architectId, required String builderId}) {
    UiBootState().write(
      scope: 'project',
      projectRoot: projectRoot,
      sidebarCollapsed: false,
    );
    File('$configDir/config.json').writeAsStringSync(
      jsonEncode({
        'workspace_tabs': [
          {
            'title': 'Architect',
            'agent': 'claude',
            'cwd': projectRoot,
            'model': 'Default',
            'effort': 'Default',
            'session_id': architectId,
            'input_text': '',
            'attachment_paths': <String>[],
            'queued_prompts': <Map<String, dynamic>>[],
          },
          {
            'title': 'Builder',
            'agent': 'claude',
            'cwd': projectRoot,
            'model': 'Default',
            'effort': 'Default',
            'session_id': builderId,
            'input_text': '',
            'attachment_paths': <String>[],
            'queued_prompts': <Map<String, dynamic>>[],
          },
        ],
        'active_workspace_index': 0,
        'display_preferences': {'relay_layout': 'sideBySide'},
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

  testWidgets(
    '1. opening the pair is paused and quiet; selecting Auto sends nothing',
    (tester) async {
      seedPair('architect-ap-1', 'builder-ap-1');
      writeConfig(architectId: 'architect-ap-1', builderId: 'builder-ap-1');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      await openTestProject(tester);

      expect(
        find.byKey(const ValueKey('crew-autopilot-status')),
        findsOneWidget,
      );
      expect(find.text('Paused'), findsOneWidget);
      expect(inhibitor.acquireCalls, 0);

      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // Choosing Auto alone is quiet: still paused, still no acquire, no
      // Start button pressed, nothing sent.
      expect(find.text('Paused'), findsOneWidget);
      expect(inhibitor.acquireCalls, 0);

      await tester.runAsync(
        () => Process.run('git', ['init'], workingDirectory: projectRoot),
      );
    },
  );

  testWidgets(
    '2. Start with clean composers acquires keep-awake once and admits '
    'one completed reply to only the exact partner session',
    (tester) async {
      final sentinelPath = '$home/ap2-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: sentinelPath,
        ),
      );
      seedPair('architect-ap-2', 'builder-ap-2');
      writeConfig(architectId: 'architect-ap-2', builderId: 'builder-ap-2');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);

      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(inhibitor.acquireCalls, 1);
      expect(find.text('Running'), findsOneWidget);

      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-ap-2'),
      );
      final builderPane = find.byKey(const ValueKey('relay-pane-builder-ap-2'));

      // Human input is locked out of BOTH composers while running.
      expect(
        find.descendant(
          of: architectPane,
          matching: find.byKey(
            const ValueKey('crew-composer-lock-explanation'),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: builderPane,
          matching: find.byKey(
            const ValueKey('crew-composer-lock-explanation'),
          ),
        ),
        findsOneWidget,
      );

      // Trigger a real Architect turn the SAME way an owner normally
      // would, then let autopilot's own reaction point pick up the
      // resulting real completed reply and deliver it -- never a
      // synthesized click on the manual forward button. `/send` is a
      // real streaming call that only returns once the WHOLE turn
      // finishes, exactly like `_sendPromptToSession` itself. It must
      // never go through `tester.runAsync()` here: this same test is
      // what releases the sentinel that call is blocked on, and
      // `runAsync()` rejects a second, overlapping call, so awaiting one
      // long-lived call here would make every later `pumpForAWhile` in
      // this test throw "Reentrant call to runAsync() denied" instead of
      // pumping at all. A genuinely detached, unawaited real socket call
      // (real I/O completes on its own regardless of the widget test's
      // fake-async zone) is the one shape that lets this test both start
      // the real turn AND keep pumping/polling while it runs.
      unawaited(_postRelaySend(port, 'architect-ap-2', 'kick off round 1'));
      // Real production completion detection here is the existing
      // active-turns poll (every real 2 seconds) noticing this session's
      // id LEAVE the bridge's own active set -- it must first see it
      // ENTER that set, or there is nothing to leave. Give it a real
      // chance to observe the turn genuinely in flight before releasing
      // the reply.
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(sentinelPath).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);

      // The real completed reply was admitted to the exact partner
      // (Builder) session -- its composer now carries the relay pointer
      // this delivery actually sent, and the receiving role flashed.
      expect(
        find.descendant(
          of: builderPane,
          matching: find.textContaining('do the next thing'),
        ),
        findsWidgets,
      );
    },
  );

  testWidgets('3. existing owner text prevents Start, survives exactly, sends '
      'nothing, and shows Waiting on you', (tester) async {
    seedPair('architect-ap-3', 'builder-ap-3');
    writeConfig(architectId: 'architect-ap-3', builderId: 'builder-ap-3');

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));
    await openTestProject(tester);

    final architectPane = find.byKey(
      const ValueKey('relay-pane-architect-ap-3'),
    );
    final composerField = find.descendant(
      of: architectPane,
      matching: find.byType(TextField),
    );
    await tester.enterText(composerField, 'a real owner draft');
    await pumpForAWhile(tester, total: const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('crew-start')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    expect(find.text('Waiting on you'), findsOneWidget);
    expect(inhibitor.acquireCalls, 0);
    final field = tester.widget<TextField>(composerField);
    expect(field.controller?.text, 'a real owner draft');
    await expectNoOverflowAt140Percent(tester);
  });

  testWidgets('4. Pause releases keep-awake once, switching to Manual restores '
      'typing and preserves the draft, and Close returns to the ordinary '
      'project view with a paused reopen', (tester) async {
    seedPair('architect-ap-4', 'builder-ap-4');
    writeConfig(architectId: 'architect-ap-4', builderId: 'builder-ap-4');
    // This test's own final pumpWidget() replaces the whole tree a second
    // time (simulating a restart); real, in-flight backend I/O from that
    // final boot can still be landing after the test body returns, and it
    // was racing the NEXT test's setUp() wiping the shared session
    // directory out from under it. A short real-time flush here, before
    // that teardown runs, gives it room to finish first.
    addTearDown(() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 1)),
      );
    });

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));
    await openTestProject(tester);

    await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('crew-start')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(inhibitor.acquireCalls, 1);
    expect(inhibitor.releaseCalls, 0);

    await tester.tap(find.byKey(const ValueKey('crew-pause')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Paused'), findsOneWidget);
    expect(inhibitor.releaseCalls, 1);

    // Switch to Manual, type a real draft, and prove it lands -- the
    // composer must be genuinely usable again, not still locked.
    await tester.tap(find.byKey(const ValueKey('crew-mode-manual')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    final architectPane = find.byKey(
      const ValueKey('relay-pane-architect-ap-4'),
    );
    expect(
      find.descendant(
        of: architectPane,
        matching: find.byKey(const ValueKey('crew-composer-lock-explanation')),
      ),
      findsNothing,
    );
    final composerField = find.descendant(
      of: architectPane,
      matching: find.byType(TextField),
    );
    await tester.enterText(composerField, 'manual draft after pause');
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    final field = tester.widget<TextField>(composerField);
    expect(field.controller?.text, 'manual draft after pause');

    // Close performs the same safe pause (already proven above by the
    // Pause button), never deletes, unpairs, stops or closes either
    // underlying chat, and genuinely returns to the ordinary project
    // view -- the crew workspace itself is gone from the tree, not just
    // relabelled.
    await tester.tap(find.byKey(const ValueKey('crew-close')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);

    // Reopening the paired project (the real "reopen" trigger -- tapping
    // it in the sidebar) shows the crew workspace again, paused. Neither
    // chat was deleted or unpaired by Close: the exact same pair resolves
    // and the same relay-pane keys render.
    await tester.tap(find.text('Projects'));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    // The project row's own key is derived internally from the project's
    // real id (backend-assigned, not the raw path this test wrote into
    // config.json) -- its displayed name is the one stable, test-known
    // identity to tap by.
    await tester.tap(find.text('Test Project').first);
    await pumpForAWhile(tester, total: const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('relay-pane-architect-ap-4')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('relay-pane-builder-ap-4')),
      findsOneWidget,
    );

    // A fresh mount from the same disposable, disk-backed config (a
    // simulated restart after a prior active run) also comes back
    // paused -- running state is never persisted or inferred from a
    // stale session status.
    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('crew-workspace')), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);
    await expectNoOverflowAt140Percent(tester);
  });

  testWidgets(
    '5. Pause during a genuinely still-running real turn never stops it; '
    'the turn finishes on its own, its reply is not forwarded, and '
    'keep-awake releases exactly once',
    (tester) async {
      final sentinelPath = '$home/ap5-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: sentinelPath,
        ),
      );
      seedPair('architect-ap-5', 'builder-ap-5');
      writeConfig(architectId: 'architect-ap-5', builderId: 'builder-ap-5');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      expect(inhibitor.acquireCalls, 1);

      unawaited(_postRelaySend(port, 'architect-ap-5', 'kick off round 1'));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );

      // The real turn is genuinely still running (blocked on its own
      // sentinel) when Pause is pressed.
      final beforePause = jsonDecode(
        File('$sessDir/architect-ap-5.json').readAsStringSync(),
      );
      expect(
        (beforePause['turns'] as List).last['status'],
        'running',
        reason: 'the real turn must genuinely still be in flight',
      );

      await tester.tap(find.byKey(const ValueKey('crew-pause')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Paused'), findsOneWidget);
      expect(
        inhibitor.releaseCalls,
        1,
        reason: 'Pause releases keep-awake exactly once',
      );

      // Pause never calls Stop/interrupt -- the turn is still running,
      // untouched, right after Pause.
      final afterPause = jsonDecode(
        File('$sessDir/architect-ap-5.json').readAsStringSync(),
      );
      expect(
        (afterPause['turns'] as List).last['status'],
        'running',
        reason: 'Pause must never stop, interrupt or cancel a running turn',
      );

      // Let the real turn finish on its own.
      await tester.runAsync(() => File(sentinelPath).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);

      final afterFinish = jsonDecode(
        File('$sessDir/architect-ap-5.json').readAsStringSync(),
      );
      expect(
        (afterFinish['turns'] as List).last['status'],
        'completed',
        reason: 'the turn finished on its own -- Pause never interrupted it',
      );
      // But its reply was never forwarded: autopilot was paused before
      // the completion boundary fired.
      final builderPane = find.byKey(const ValueKey('relay-pane-builder-ap-5'));
      expect(
        find.descendant(
          of: builderPane,
          matching: find.textContaining('do the next thing'),
        ),
        findsNothing,
        reason: 'a paused autopilot must never forward a completed reply',
      );
      expect(find.text('Paused'), findsOneWidget);
    },
  );

  testWidgets('6. All done performs the same safe pause, releases keep-awake, '
      'sends and stops nothing, and Start clears it for a fresh run', (
    tester,
  ) async {
    seedPair('architect-ap-6', 'builder-ap-6');
    writeConfig(architectId: 'architect-ap-6', builderId: 'builder-ap-6');

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(tester, total: const Duration(seconds: 3));
    await openTestProject(tester);

    await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.byKey(const ValueKey('crew-start')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(inhibitor.acquireCalls, 1);
    expect(find.text('Running'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('crew-all-done')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    // The button itself is also labelled "All done" -- assert on the
    // status's own key, not a plain text search that also matches it.
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
          .data,
      'All done',
    );
    expect(
      inhibitor.releaseCalls,
      1,
      reason: 'All done releases keep-awake exactly once, same as Pause',
    );
    await expectNoOverflowAt140Percent(tester);

    // Neither chat was touched -- both panes still render, both
    // composers exist, nothing was sent or closed.
    expect(
      find.byKey(const ValueKey('relay-pane-architect-ap-6')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('relay-pane-builder-ap-6')),
      findsOneWidget,
    );

    // Start clears the All-done status and begins a fresh run.
    await tester.tap(find.byKey(const ValueKey('crew-start')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Running'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
          .data,
      isNot('All done'),
    );
    expect(inhibitor.acquireCalls, 2, reason: 'a fresh run acquires again');
  });

  testWidgets('7. a malformed reply stops truthfully with no forward, and '
      'late keep-awake acquisition after an automatic stop is released and '
      'never resurrects running state', (tester) async {
    final sentinelPath = '$home/ap7-release.sentinel';
    addTearDown(() {
      final sentinel = File(sentinelPath);
      if (sentinel.existsSync()) sentinel.deleteSync();
    });
    fakeClaudeScript = await tester.runAsync(
      () => writeHandoffClaudeBinary(
        home,
        toRole: 'Builder',
        rawReply: 'just some ordinary prose, not a handoff at all',
        sentinelPath: sentinelPath,
      ),
    );
    seedPair('architect-ap-7', 'builder-ap-7');
    writeConfig(architectId: 'architect-ap-7', builderId: 'builder-ap-7');

    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 3),
      keepServerBusyPort: port,
    );
    await openTestProject(tester);
    await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 1),
      keepServerBusyPort: port,
    );
    // This run's own acquire() is deliberately held back -- it will
    // still be in flight once the malformed reply below auto-pauses
    // this run, proving the late-acquisition requirement.
    inhibitor.deferNextAcquire = true;
    await tester.tap(find.byKey(const ValueKey('crew-start')));
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 1),
      keepServerBusyPort: port,
    );

    unawaited(_postRelaySend(port, 'architect-ap-7', 'kick off round 1'));
    // The active-turns poll must see this session genuinely active
    // before it can ever see it leave that set -- the same real
    // requirement test 2/5 already established.
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 3),
      keepServerBusyPort: port,
    );
    await tester.runAsync(() => File(sentinelPath).create(recursive: true));
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 8),
      keepServerBusyPort: port,
    );
    expect(tester.takeException(), isNull);

    // A reply that never parses as a real Start/Complete handoff stops
    // truthfully -- never a duplicate/admitted forward, never left
    // showing Running forever.
    expect(find.text('Running'), findsNothing);
    expect(
      find.text('Stopped: the last reply was not a valid handoff'),
      findsOneWidget,
    );
    final builderPane = find.byKey(const ValueKey('relay-pane-builder-ap-7'));
    expect(
      find.descendant(
        of: builderPane,
        matching: find.textContaining('just some ordinary prose'),
      ),
      findsNothing,
      reason: 'a malformed reply is never forwarded',
    );
    await expectNoOverflowAt140Percent(tester);

    // Late keep-awake acquisition: the fake inhibitor's acquire() call
    // for this now-stopped run resolves AFTER the stop already
    // happened -- the accepted controller must release it immediately
    // and never resurrect Running.
    inhibitor.completeLateAcquire();
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Running'), findsNothing);
    expect(
      inhibitor.releaseCalls,
      greaterThanOrEqualTo(1),
      reason: 'a late-arriving lease for an already-ended run is released',
    );
  });

  testWidgets(
    '8. the controls, lock explanation and every primary status remain '
    'readable with no overflow at 1500x800, both 100% and 140%',
    (tester) async {
      seedPair('architect-ap-8', 'builder-ap-8');
      writeConfig(architectId: 'architect-ap-8', builderId: 'builder-ap-8');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(tester, total: const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      await openTestProject(tester);

      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      // Locked composers' one-line explanation must be readable too.
      expect(
        find.byKey(const ValueKey('crew-composer-lock-explanation')),
        findsWidgets,
      );

      binding.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(binding.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpForAWhile(tester, total: const Duration(seconds: 2));
      expect(
        tester.takeException(),
        isNull,
        reason:
            'no overflow at 1500x800, 140% text scale, autopilot controls '
            'and lock explanation visible',
      );
      expect(find.text('Running'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('crew-composer-lock-explanation')),
        findsWidgets,
      );
    },
  );

  testWidgets(
    '9. the Architect working light goes idle -> active -> idle, matching '
    'real session busy state, independent of Auto/Start',
    (tester) async {
      final sentinelPath = '$home/ap9-release.sentinel';
      addTearDown(() {
        final sentinel = File(sentinelPath);
        if (sentinel.existsSync()) sentinel.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: sentinelPath,
        ),
      );
      seedPair('architect-ap-9', 'builder-ap-9');
      writeConfig(architectId: 'architect-ap-9', builderId: 'builder-ap-9');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);

      // Idle before anything runs -- no Auto, no Start needed at all.
      expect(_lightColor(tester, 'architect'), _muted);

      unawaited(_postRelaySend(port, 'architect-ap-9', 'kick off round 1'));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      expect(
        _lightColor(tester, 'architect'),
        _accent,
        reason:
            'a real turn genuinely in flight lights the role, not a '
            'flash color',
      );

      await tester.runAsync(() => File(sentinelPath).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 4),
        keepServerBusyPort: port,
      );
      expect(_lightColor(tester, 'architect'), _muted);
    },
  );

  testWidgets(
    '10. a target-busy outcome and a real delivery failure are both real, '
    'both pause truthfully with no forward, and are visibly distinct',
    (tester) async {
      // Phase A: RelayPending -- the target (Builder) is genuinely still
      // busy on its OWN real turn when the Architect's completed reply
      // tries to reach it. Builder's own busy turn is started through
      // its OWN real composer/send button (never a second raw HTTP
      // send racing the poll) -- the app's local `_sendingSessionIds`
      // bookkeeping is set synchronously the moment that button is
      // pressed, so there is no timing window where the check could see
      // Builder as anything but genuinely busy.
      final builderBusySentinel = '$home/ap10a-builder-busy.sentinel';
      final architectSentinel = '$home/ap10a-architect.sentinel';
      addTearDown(() {
        for (final path in [builderBusySentinel, architectSentinel]) {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        }
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: builderBusySentinel,
        ),
      );
      seedPair('architect-ap-10a', 'builder-ap-10a');
      writeConfig(architectId: 'architect-ap-10a', builderId: 'builder-ap-10a');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);

      final builderPaneA = find.byKey(
        const ValueKey('relay-pane-builder-ap-10a'),
      );
      final builderComposerA = find.descendant(
        of: builderPaneA,
        matching: find.byType(TextField),
      );
      await tester.enterText(builderComposerA, 'busy filler');
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(
        find.descendant(
          of: builderPaneA,
          matching: find.byIcon(Icons.arrow_upward),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      // Auto + Start only now -- the owner-text guard would otherwise
      // block Start on Builder's own just-sent (now-cleared) composer,
      // but a real turn already in flight is a separate, legitimate
      // busy state, not owner text.
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      // Architect's real turn is a genuinely separate, controlled
      // invocation of the SAME shared binary -- its own marker names
      // its own sentinel, regardless of what order the OS happens to
      // schedule the two processes in.
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-10a',
          _controlledMessage('kick off round 1', sentinel: architectSentinel),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(
        () => File(architectSentinel).create(recursive: true),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsNothing);
      expect(
        find.text('Stopped: the target session is busy'),
        findsOneWidget,
        reason: 'RelayPending is plainly distinct from RelayFailed',
      );
      await expectNoOverflowAt140Percent(tester);

      // Cleanup: release Builder's own held turn.
      await tester.runAsync(
        () => File(builderBusySentinel).create(recursive: true),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );

      // Phase B: RelayFailed -- the target's own real turn, triggered by
      // the delivery's own production send, ends with a genuine backend
      // error (never a hand-set status). Architect's own kickoff turn is
      // explicitly marked to succeed; Builder's resulting turn (its own
      // prompt is production-generated, never carries a marker) uses
      // this binary's plain, unmarked default -- set to fail.
      final architectSentinelB = '$home/ap10b-architect.sentinel';
      addTearDown(() {
        final f = File(architectSentinelB);
        if (f.existsSync()) f.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          endWithBackendError: true,
        ),
      );
      seedPair('architect-ap-10b', 'builder-ap-10b');
      writeConfig(architectId: 'architect-ap-10b', builderId: 'builder-ap-10b');
      await tester.tap(find.text('Projects'));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.text('Test Project').last);
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 2),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-10b',
          _controlledMessage(
            'kick off round 1',
            sentinel: architectSentinelB,
            error: false,
          ),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(
        () => File(architectSentinelB).create(recursive: true),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsNothing);
      expect(
        find.text('Stopped: the delivery could not be confirmed'),
        findsOneWidget,
        reason:
            'RelayFailed reads differently from RelayPending, both '
            'real, both a plain safe pause',
      );
      await expectNoOverflowAt140Percent(tester);
    },
  );

  testWidgets(
    '11. a repeated round after one accepted delivery stops truthfully '
    'with no second/duplicate forward',
    (tester) async {
      final roundOneSentinel = '$home/ap11-round1.sentinel';
      addTearDown(() {
        final f = File(roundOneSentinel);
        if (f.existsSync()) f.deleteSync();
      });
      // Real chain, scripted by content each earlier real reply carried:
      // Architect Start 1 -> (Builder) Start 1 back -> (Architect) Start 1
      // AGAIN = the same role repeating a round it already produced.
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          rules: [
            (
              contains: 'do the next thing',
              reply: 'Start 1\n\nTo Architect:\nback-to-architect\n',
              sentinel: '',
            ),
            (
              contains: 'back-to-architect',
              reply: 'Start 1\n\nTo Builder:\nrepeat-of-round-one\n',
              sentinel: '',
            ),
          ],
        ),
      );
      seedPair('architect-ap-11', 'builder-ap-11');
      writeConfig(architectId: 'architect-ap-11', builderId: 'builder-ap-11');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      unawaited(
        _postRelaySend(
          port,
          'architect-ap-11',
          _controlledMessage('kick off round 1', sentinel: roundOneSentinel),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(
        () => File(roundOneSentinel).create(recursive: true),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 12),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsNothing);
      expect(find.text('Stopped: waiting for a new round'), findsOneWidget);
      // Builder received exactly one forwarded turn: the repeat was never
      // admitted as a second delivery.
      final builderTurns =
          jsonDecode(
                File('$sessDir/builder-ap-11.json').readAsStringSync(),
              )['turns']
              as List;
      expect(builderTurns.length, 1);
      await expectNoOverflowAt140Percent(tester);
    },
  );

  testWidgets(
    '12. a source turn that ends in a real backend error stops truthfully '
    'with no forward',
    (tester) async {
      final sentinelPath = '$home/ap12.sentinel';
      addTearDown(() {
        final f = File(sentinelPath);
        if (f.existsSync()) f.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: sentinelPath,
          endWithBackendError: true,
        ),
      );
      seedPair('architect-ap-12', 'builder-ap-12');
      writeConfig(architectId: 'architect-ap-12', builderId: 'builder-ap-12');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      unawaited(_postRelaySend(port, 'architect-ap-12', 'kick off round 1'));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(sentinelPath).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsNothing);
      expect(find.text('Stopped: a turn ended in an error'), findsOneWidget);
      final builderPane = find.byKey(
        const ValueKey('relay-pane-builder-ap-12'),
      );
      expect(
        find.descendant(
          of: builderPane,
          matching: find.textContaining('do the next thing'),
        ),
        findsNothing,
        reason: 'a source turn that ended in error is never forwarded',
      );
      await expectNoOverflowAt140Percent(tester);
    },
  );

  testWidgets(
    '13. a real provider-limit reply stops truthfully with no forward',
    (tester) async {
      final sentinelPath = '$home/ap13.sentinel';
      addTearDown(() {
        final f = File(sentinelPath);
        if (f.existsSync()) f.deleteSync();
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          rawReply: "You've hit your session limit · resets 11:30pm",
          sentinelPath: sentinelPath,
        ),
      );
      seedPair('architect-ap-13', 'builder-ap-13');
      writeConfig(architectId: 'architect-ap-13', builderId: 'builder-ap-13');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      unawaited(_postRelaySend(port, 'architect-ap-13', 'kick off round 1'));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(sentinelPath).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsNothing);
      expect(find.text('Stopped: a usage limit was reached'), findsOneWidget);
      final builderPane = find.byKey(
        const ValueKey('relay-pane-builder-ap-13'),
      );
      expect(
        find.descendant(
          of: builderPane,
          matching: find.textContaining('session limit'),
        ),
        findsNothing,
        reason: 'the account limit notice is never forwarded as a reply',
      );
      await expectNoOverflowAt140Percent(tester);
    },
  );

  testWidgets(
    '14. a confirmed handoff flashes the receiving role for real, clears '
    'at 12 seconds, and a second confirmed handoff to the same role '
    'replaces the timer instead of extending or disappearing early',
    (tester) async {
      final s0 = '$home/ap14-arch1.sentinel';
      final sb1 = '$home/ap14-builder1.sentinel';
      final sa1 = '$home/ap14-arch2.sentinel';
      final sb2 = '$home/ap14-builder2.sentinel';
      final never = '$home/ap14-never.sentinel';
      addTearDown(() {
        for (final path in [s0, sb1, sa1, sb2, never]) {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        }
      });
      // Architect r1 -> Builder (r1 back) -> Architect (r2 to Builder) ->
      // Builder (r2 back) -> Architect held forever. Each hop's
      // completion is released by hand, so every timestamp is real.
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          rules: [
            (
              contains: 'do the next thing',
              reply: 'Start 1\n\nTo Architect:\nback-to-architect\n',
              sentinel: sb1,
            ),
            (
              contains: 'back-to-architect',
              reply: 'Start 2\n\nTo Builder:\nsecond-for-builder\n',
              sentinel: sa1,
            ),
            (
              contains: 'second-for-builder',
              reply: 'Start 2\n\nTo Architect:\nfinal-to-architect\n',
              sentinel: sb2,
            ),
            (contains: 'final-to-architect', reply: null, sentinel: never),
          ],
        ),
      );
      seedPair('architect-ap-14', 'builder-ap-14');
      writeConfig(architectId: 'architect-ap-14', builderId: 'builder-ap-14');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      Future<void> release(String path, int seconds) async {
        await tester.runAsync(() => File(path).create(recursive: true));
        await pumpForAWhile(
          tester,
          total: Duration(seconds: seconds),
          keepServerBusyPort: port,
        );
      }

      unawaited(
        _postRelaySend(
          port,
          'architect-ap-14',
          _controlledMessage('kick off round 1', sentinel: s0),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await release(s0, 4);
      expect(_lightColor(tester, 'builder'), _green, reason: 'builder busy');
      // Builder finishes its own turn: the delivery to it is now
      // confirmed, so the flash starts. Builder is idle from here on, so
      // the green is the flash, not the working color.
      final flash1 = DateTime.now();
      await release(sb1, 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      expect(_lightColor(tester, 'builder'), _green);

      // Round 2 (Architect -> Builder) is confirmed a few seconds later.
      await release(sa1, 2);
      await release(sb2, 2);
      final flash2 = DateTime.now();
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      expect(
        flash2.difference(flash1) < const Duration(seconds: 11),
        isTrue,
        reason: 'round 2 must land before the first flash could expire',
      );

      // Past the FIRST timer's 12s mark, still lit: only the replaced
      // timer can be keeping it on.
      final wait =
          const Duration(seconds: 13) - DateTime.now().difference(flash1);
      if (wait > Duration.zero) {
        await pumpForAWhile(tester, total: wait, keepServerBusyPort: port);
      }
      expect(_lightColor(tester, 'builder'), _green);

      // And it clears 12s after the SECOND confirmation.
      final untilClear =
          const Duration(seconds: 13) - DateTime.now().difference(flash2);
      await pumpForAWhile(
        tester,
        total: untilClear > Duration.zero ? untilClear : Duration.zero,
        keepServerBusyPort: port,
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      expect(_lightColor(tester, 'builder'), isNot(_green));
      // Own the last held turn: let it settle before the case ends.
      await release(never, 5);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '15. Pause, Manual and All done each cancel a pending flash timer and '
    'release a late-arriving keep-awake acquire without resurrecting '
    'running state; Close does the same for keep-awake',
    (tester) async {
      Future<void> runExit({
        required String suffix,
        required Future<void> Function() tapExit,
        required String expectedStatusAfter,
        bool expectWorkspaceGone = false,
      }) async {
        final round1Sentinel = '$home/ap15$suffix-round1.sentinel';
        final builderOwnSentinel = '$home/ap15$suffix-builder-own.sentinel';
        addTearDown(() {
          for (final path in [round1Sentinel, builderOwnSentinel]) {
            final f = File(path);
            if (f.existsSync()) f.deleteSync();
          }
        });
        fakeClaudeScript = await tester.runAsync(
          () => writeHandoffClaudeBinary(
            home,
            toRole: 'Builder',
            rules: [
              (
                contains: 'do the next thing',
                reply: 'Start 1\n\nTo Architect:\nfinal-to-architect\n',
                sentinel: builderOwnSentinel,
              ),
              (
                contains: 'final-to-architect',
                reply: null,
                sentinel: '$home/ap15$suffix-never.sentinel',
              ),
            ],
          ),
        );
        final architectId = 'architect-ap15$suffix';
        final builderId = 'builder-ap15$suffix';
        seedPair(architectId, builderId);
        writeConfig(architectId: architectId, builderId: builderId);

        if (find.byKey(const ValueKey('crew-workspace')).evaluate().isEmpty) {
          await tester.pumpWidget(const CrewsApp());
          await pumpForAWhile(
            tester,
            total: const Duration(seconds: 3),
            keepServerBusyPort: port,
          );
        } else {
          await tester.tap(find.text('Projects'));
          await pumpForAWhile(tester, total: const Duration(seconds: 1));
        }
        await openTestProject(tester);
        await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 1),
          keepServerBusyPort: port,
        );
        inhibitor.deferNextAcquire = true;
        final releasesBefore = inhibitor.releaseCalls;
        await tester.tap(find.byKey(const ValueKey('crew-start')));
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 1),
          keepServerBusyPort: port,
        );

        unawaited(
          _postRelaySend(
            port,
            architectId,
            _controlledMessage('kick off round 1', sentinel: round1Sentinel),
          ),
        );
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 3),
          keepServerBusyPort: port,
        );
        await tester.runAsync(
          () => File(round1Sentinel).create(recursive: true),
        );
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 7),
          keepServerBusyPort: port,
        );
        await tester.runAsync(
          () => File(builderOwnSentinel).create(recursive: true),
        );
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 3),
          keepServerBusyPort: port,
        );
        expect(tester.takeException(), isNull);
        if (!expectWorkspaceGone) {
          expect(
            _lightColor(tester, 'builder'),
            _green,
            reason: 'genuinely flashing before the exit is pressed',
          );
        }

        await tapExit();
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 1),
          keepServerBusyPort: port,
        );
        expect(tester.takeException(), isNull);

        if (expectWorkspaceGone) {
          expect(find.byKey(const ValueKey('crew-workspace')), findsNothing);
        } else {
          expect(
            tester
                .widget<Text>(
                  find.byKey(const ValueKey('crew-autopilot-status')),
                )
                .data,
            expectedStatusAfter,
          );
          expect(
            _lightColor(tester, 'builder'),
            isNot(_green),
            reason:
                'the exit cancels any pending flash timer, not only '
                'keep-awake',
          );
        }

        // Own the held final turn: release it and let it settle before
        // this case tears down or switches projects.
        await tester.runAsync(
          () =>
              File('$home/ap15$suffix-never.sentinel').create(recursive: true),
        );
        await pumpForAWhile(
          tester,
          total: const Duration(seconds: 5),
          keepServerBusyPort: port,
        );
        expect(tester.takeException(), isNull);

        // Late keep-awake acquisition for THIS now-ended run resolves
        // after the exit already happened -- must be released
        // immediately, never resurrecting Running.
        inhibitor.completeLateAcquire();
        await pumpForAWhile(tester, total: const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(find.text('Running'), findsNothing);
        expect(
          inhibitor.releaseCalls,
          greaterThan(releasesBefore),
          reason:
              'a late-arriving lease for an already-ended run is '
              'released',
        );
      }

      await runExit(
        suffix: 'pause',
        tapExit: () => tester.tap(find.byKey(const ValueKey('crew-pause'))),
        expectedStatusAfter: 'Paused',
      );
      await runExit(
        suffix: 'manual',
        tapExit: () =>
            tester.tap(find.byKey(const ValueKey('crew-mode-manual'))),
        expectedStatusAfter: 'Paused',
      );
      await runExit(
        suffix: 'alldone',
        tapExit: () => tester.tap(find.byKey(const ValueKey('crew-all-done'))),
        expectedStatusAfter: 'All done',
      );
      await runExit(
        suffix: 'close',
        tapExit: () => tester.tap(find.byKey(const ValueKey('crew-close'))),
        expectedStatusAfter: '',
        expectWorkspaceGone: true,
      );
    },
  );

  testWidgets(
    '16. dispose cancels any remaining flash timer cleanly, with no stray '
    'setState-after-dispose error once it would have fired',
    (tester) async {
      final round1Sentinel = '$home/ap16-round1.sentinel';
      final builderOwnSentinel = '$home/ap16-builder-own.sentinel';
      addTearDown(() {
        for (final path in [round1Sentinel, builderOwnSentinel]) {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        }
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          rules: [
            (
              contains: 'do the next thing',
              reply: 'Start 1\n\nTo Architect:\nfinal-to-architect\n',
              sentinel: builderOwnSentinel,
            ),
            (
              contains: 'final-to-architect',
              reply: null,
              sentinel: '$home/ap16-never.sentinel',
            ),
          ],
        ),
      );
      seedPair('architect-ap-16', 'builder-ap-16');
      writeConfig(architectId: 'architect-ap-16', builderId: 'builder-ap-16');

      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );

      unawaited(
        _postRelaySend(
          port,
          'architect-ap-16',
          _controlledMessage('kick off round 1', sentinel: round1Sentinel),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(round1Sentinel).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 7),
        keepServerBusyPort: port,
      );
      await tester.runAsync(
        () => File(builderOwnSentinel).create(recursive: true),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(_lightColor(tester, 'builder'), _green);

      // A flash timer is now genuinely pending. Replacing the whole tree
      // disposes the State that owns it -- dispose()'s own cleanup must
      // cancel it, so it never fires against a gone widget.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 13),
        keepServerBusyPort: port,
      );
      expect(
        tester.takeException(),
        isNull,
        reason:
            'no stray timer firing after dispose across the original '
            '12-second window',
      );
    },
  );

  Future<void> bootAutoStart(WidgetTester tester, {bool start = true}) async {
    await tester.pumpWidget(const CrewsApp());
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 3),
      keepServerBusyPort: port,
    );
    await openTestProject(tester);
    await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 1),
      keepServerBusyPort: port,
    );
    if (start) {
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
    }
  }

  String barText(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('crew-stop-bar-text')))
      .data!;

  bool continueEnabled(WidgetTester tester) =>
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('crew-continue')))
          .onPressed !=
      null;

  int turnsWithKey(String sessionId, String needle) {
    final turns =
        jsonDecode(File('$sessDir/$sessionId.json').readAsStringSync())['turns']
            as List;
    return turns
        .where((t) => '${t['handoff_admission_key']}'.contains(needle))
        .length;
  }

  testWidgets(
    '17. a failed delivery keeps its exact candidate; one Continue retries '
    'it through the same identity, once, and holds the computer awake once',
    (tester) async {
      final arch = '$home/ap17-arch.sentinel';
      final never = '$home/ap17-never.sentinel';
      addTearDown(() {
        for (final p in [arch, never]) {
          final f = File(p);
          if (f.existsSync()) f.deleteSync();
        }
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          endWithBackendError: true,
        ),
      );
      seedPair('architect-ap-17', 'builder-ap-17');
      writeConfig(architectId: 'architect-ap-17', builderId: 'builder-ap-17');
      await bootAutoStart(tester);
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-17',
          _controlledMessage('kick off round 1', sentinel: arch, error: false),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(arch).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
            .data,
        'Stopped: the delivery could not be confirmed',
      );
      expect(barText(tester), contains('same handoff'));
      expect(continueEnabled(tester), isTrue);
      expect(inhibitor.acquireCalls, 1);
      final before = turnsWithKey('builder-ap-17', 'start1');

      // The retry now succeeds; the resulting Builder turn is held.
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: never,
        ),
      );
      final button = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('crew-continue')),
      );
      button.onPressed!();
      button.onPressed!();
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      expect(inhibitor.acquireCalls, 2, reason: 'one resume, one hold');
      expect(
        turnsWithKey('builder-ap-17', 'start1'),
        lessThanOrEqualTo(before + 1),
        reason: 'the same admission key: at most one more logical handoff',
      );
      expect(find.byKey(const ValueKey('crew-stop-bar')), findsNothing);
      await tester.runAsync(() => File(never).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 4),
        keepServerBusyPort: port,
      );
    },
  );

  testWidgets(
    '18. target busy: the queue owns the handoff; Continue resumes waiting '
    'and dispatches nothing',
    (tester) async {
      final busy = '$home/ap18-busy.sentinel';
      final arch = '$home/ap18-arch.sentinel';
      final never = '$home/ap18-never.sentinel';
      addTearDown(() {
        for (final p in [busy, arch, never]) {
          final f = File(p);
          if (f.existsSync()) f.deleteSync();
        }
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: busy,
          rules: [
            (contains: 'do the next thing', reply: null, sentinel: never),
          ],
        ),
      );
      seedPair('architect-ap-18', 'builder-ap-18');
      writeConfig(architectId: 'architect-ap-18', builderId: 'builder-ap-18');
      await tester.pumpWidget(const CrewsApp());
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await openTestProject(tester);
      final pane = find.byKey(const ValueKey('relay-pane-builder-ap-18'));
      await tester.enterText(
        find.descendant(of: pane, matching: find.byType(TextField)),
        'busy filler',
      );
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(
        find.descendant(of: pane, matching: find.byIcon(Icons.arrow_upward)),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 1),
        keepServerBusyPort: port,
      );
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-18',
          _controlledMessage('kick off round 1', sentinel: arch),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(arch).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
            .data,
        'Stopped: the target session is busy',
      );
      expect(barText(tester), contains('queued'));
      expect(continueEnabled(tester), isTrue);
      final acquiresBefore = inhibitor.acquireCalls;
      final turnsBefore =
          (jsonDecode(
                    File('$sessDir/builder-ap-18.json').readAsStringSync(),
                  )['turns']
                  as List)
              .length;

      final button = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('crew-continue')),
      );
      button.onPressed!();
      button.onPressed!();
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 2),
        keepServerBusyPort: port,
      );
      expect(find.text('Running'), findsOneWidget);
      expect(inhibitor.acquireCalls, acquiresBefore + 1);
      expect(
        (jsonDecode(
                  File('$sessDir/builder-ap-18.json').readAsStringSync(),
                )['turns']
                as List)
            .length,
        turnsBefore,
        reason: 'Continue dispatched nothing: the queue owns the handoff',
      );

      // Builder frees up; the queued handoff is admitted once.
      await tester.runAsync(() => File(busy).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(turnsWithKey('builder-ap-18', 'start1'), 1);
      await tester.runAsync(() => File(never).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
    },
  );

  testWidgets(
    '19. usage limit: Continue re-checks first and sends nothing while the '
    'limit still shows; once clear, one press resumes exactly once',
    (tester) async {
      final arch = '$home/ap19-arch.sentinel';
      final arch2 = '$home/ap19-arch2.sentinel';
      final never = '$home/ap19-never.sentinel';
      addTearDown(() {
        for (final p in [arch, arch2, never]) {
          final f = File(p);
          if (f.existsSync()) f.deleteSync();
        }
      });
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          rawReply: "You've hit your session limit · resets 11:30pm",
        ),
      );
      seedPair('architect-ap-19', 'builder-ap-19');
      writeConfig(architectId: 'architect-ap-19', builderId: 'builder-ap-19');
      await bootAutoStart(tester);
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-19',
          _controlledMessage('kick off round 1', sentinel: arch),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(arch).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 8),
        keepServerBusyPort: port,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
            .data,
        'Stopped: a usage limit was reached',
      );
      expect(continueEnabled(tester), isTrue);
      final acquires = inhibitor.acquireCalls;

      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('crew-continue')))
          .onPressed!();
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 2),
        keepServerBusyPort: port,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('crew-autopilot-status')))
            .data,
        'Stopped: a usage limit was reached',
        reason: 'still limited: the exact reason stays visible',
      );
      expect(inhibitor.acquireCalls, acquires, reason: 'nothing held awake');
      expect(
        (jsonDecode(
                  File('$sessDir/builder-ap-19.json').readAsStringSync(),
                )['turns']
                as List)
            .length,
        0,
        reason: 'nothing was sent while the limit still shows',
      );

      // The limit clears: a real, valid reply arrives while stopped.
      fakeClaudeScript = await tester.runAsync(
        () => writeHandoffClaudeBinary(
          home,
          toRole: 'Builder',
          sentinelPath: never,
          rules: [(contains: 'zzz-never-matches', reply: null, sentinel: '')],
        ),
      );
      unawaited(
        _postRelaySend(
          port,
          'architect-ap-19',
          _controlledMessage('try again', sentinel: arch2),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File(arch2).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(continueEnabled(tester), isTrue);
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('crew-continue')))
          .onPressed!();
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Running'), findsOneWidget);
      expect(inhibitor.acquireCalls, acquires + 1);
      expect(
        (jsonDecode(
                  File('$sessDir/builder-ap-19.json').readAsStringSync(),
                )['turns']
                as List)
            .length,
        1,
        reason: 'exactly one handoff went out',
      );
      await tester.runAsync(() => File(never).create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
    },
  );

  testWidgets(
    '20. Manual never exposes an active Continue; Auto stays deliberate; a '
    'rapid double press holds awake and resumes once',
    (tester) async {
      seedPair('architect-ap-20', 'builder-ap-20');
      writeConfig(architectId: 'architect-ap-20', builderId: 'builder-ap-20');
      await bootAutoStart(tester);
      await tester.tap(find.byKey(const ValueKey('crew-pause')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      final pauseNotice = barText(tester);
      expect(pauseNotice, contains('Continue'));
      expect(continueEnabled(tester), isTrue);

      await tester.tap(find.byKey(const ValueKey('crew-mode-manual')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(continueEnabled(tester), isFalse);
      expect(find.text('Running'), findsNothing);

      // Auto retains the pause and allows a deliberate Continue.
      final acquiresBeforeAuto = inhibitor.acquireCalls;
      await tester.tap(find.byKey(const ValueKey('crew-mode-auto')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(find.text('Running'), findsNothing);
      expect(find.text('Paused'), findsOneWidget);
      expect(barText(tester), pauseNotice);
      expect(continueEnabled(tester), isTrue);
      expect(inhibitor.acquireCalls, acquiresBeforeAuto);
      await tester.tap(find.byKey(const ValueKey('crew-start')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('crew-pause')));
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      final acquires = inhibitor.acquireCalls;
      final button = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('crew-continue')),
      );
      button.onPressed!();
      button.onPressed!();
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(find.text('Running'), findsOneWidget);
      expect(inhibitor.acquireCalls, acquires + 1);
      await expectNoOverflowAt140Percent(tester);
    },
  );
}
