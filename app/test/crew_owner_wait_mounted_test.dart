// BUILD 62 mounted production oracle: a real Architect reply carrying an
// owner-directed `Owner:` question reaches the retained crew-session layer
// through the real BUILD 59 completion boundary; a fake clock (never ten real
// minutes) fires the one deadline; the visible status, keep-awake release,
// no-forward and owner-answer resume are all observed in the real app.
import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:crews_app/crew_owner_wait.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'crew_autopilot_controls_test.dart'
    show
        FakeCountingInhibitor,
        acquireWidgetBackendPortLock,
        isolatedPort,
        pumpForAWhile,
        repoRoot,
        waitForHealth,
        writeHandoffClaudeBinary,
        writeSessionFile;

class _FakeTimer implements OwnerWaitTimer {
  _FakeTimer(this.fire);
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

Future<void> _postSend(int port, String sessionId, String message) async {
  final client = HttpClient();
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
  } finally {
    client.close(force: true);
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
    backendPortLock = await acquireWidgetBackendPortLock();
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    Directory(sessDir).createSync(recursive: true);
    backend = await Process.start('python3', [
      '$repoRoot/crews_server.py',
    ], workingDirectory: repoRoot);
    unawaited(backend.exitCode);
    await waitForHealth(port);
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
  late List<_FakeTimer> timers;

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
      'crews-owner-wait-project-',
    );
    projectRoot = projectDir.path;
    addTearDown(() {
      if (projectDir.existsSync()) projectDir.deleteSync(recursive: true);
    });
    inhibitor = FakeCountingInhibitor();
    debugCrewKeepAwakeInhibitorOverride = inhibitor;
    addTearDown(() => debugCrewKeepAwakeInhibitorOverride = null);
    timers = [];
    debugCrewOwnerWaitSchedulerOverride = (after, fire) {
      expect(after, kCrewOwnerWaitLimit);
      final timer = _FakeTimer(fire);
      timers.add(timer);
      return timer;
    };
    addTearDown(() => debugCrewOwnerWaitSchedulerOverride = null);
  });

  void seedPair(String architectId, String builderId) {
    UiBootState().write(
      scope: 'project',
      projectRoot: projectRoot,
      sidebarCollapsed: false,
    );
    for (final entry in {
      architectId: ('architect', builderId),
      builderId: ('builder', architectId),
    }.entries) {
      writeSessionFile(
        sessDir,
        id: entry.key,
        relayRole: entry.value.$1,
        relayPartnerSessionId: entry.value.$2,
        projectRoot: projectRoot,
      );
    }
    File('$configDir/config.json').writeAsStringSync(
      jsonEncode({
        'workspace_tabs': [
          for (final id in [architectId, builderId])
            {
              'title': id == architectId ? 'Architect' : 'Builder',
              'agent': 'claude',
              'cwd': projectRoot,
              'model': 'Default',
              'effort': 'Default',
              'session_id': id,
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

  Future<void> openTestProject(WidgetTester tester) async {
    if (find.byKey(const ValueKey('crew-workspace')).evaluate().isNotEmpty) {
      return;
    }
    await tester.tap(find.text('Projects'));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    await tester.tap(find.text('Test Project').first);
    await pumpForAWhile(tester, total: const Duration(seconds: 2));
  }

  Future<void> startRunAndAskQuestion(
    WidgetTester tester,
    String architectId,
    String holdPath,
  ) async {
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
    unawaited(_postSend(port, architectId, 'kick off round 1'));
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 3),
      keepServerBusyPort: port,
    );
    await tester.runAsync(
      () => File('$holdPath.start').create(recursive: true),
    );
    await pumpForAWhile(
      tester,
      total: const Duration(seconds: 6),
      keepServerBusyPort: port,
    );
  }

  Future<void> writeFake(WidgetTester tester, String holdPath) async {
    fakeClaudeScript = await tester.runAsync(
      () => writeHandoffClaudeBinary(
        home,
        toRole: 'Builder',
        text: 'Owner: which port?\nStandby.',
        sentinelPath: '$holdPath.start',
        rules: [
          (contains: 'port is 8080', reply: 'Start 2\n\nTo Builder:\nproceed now\n', sentinel: '$holdPath.ans'),
          (contains: 'proceed now', reply: 'ok', sentinel: holdPath),
        ],
      ),
    );
  }

  testWidgets(
    'a real Owner: question arms one wait, the deadline stops Auto once with '
    'the plain status, and the owner answer resumes without a replay',
    (tester) async {
      final hold = '$home/ow-hold.sentinel';
      addTearDown(() {
        for (final suffix in ['', '.start', '.ans']) {
          final f = File('$hold$suffix');
          if (f.existsSync()) f.deleteSync();
        }
      });
      await writeFake(tester, hold);
      seedPair('architect-ow-1', 'builder-ow-1');
      addTearDown(() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 1)),
        );
      });
      await startRunAndAskQuestion(tester, 'architect-ow-1', hold);

      // The question reached the layer: one live deadline, Auto still
      // running, and the blocked reply was held (never forwarded).
      expect(timers, hasLength(1));
      expect(timers.single.cancelled, isFalse);
      expect(find.text('Running'), findsOneWidget);
      final builderPane = find.byKey(const ValueKey('relay-pane-builder-ow-1'));
      expect(
        find.descendant(of: builderPane, matching: find.textContaining('Standby')),
        findsNothing,
      );
      expect(inhibitor.releaseCalls, 0);

      // The deadline: exactly one stop, exact plain status; a repeated
      // callback changes nothing.
      timers.single.fire();
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(find.text('Auto stopped: waiting for Owner'), findsOneWidget);
      expect(find.text('Running'), findsNothing);
      expect(inhibitor.releaseCalls, 1);
      timers.single.fire();
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
      expect(inhibitor.releaseCalls, 1);
      expect(find.text('Auto stopped: waiting for Owner'), findsOneWidget);
      expect(timers, hasLength(1));
      expect(
        find.descendant(of: builderPane, matching: find.textContaining('Standby')),
        findsNothing,
        reason: 'no forward happened before, at or after the deadline',
      );

      // A real owner answer through the real composer resumes the run.
      final architectPane = find.byKey(
        const ValueKey('relay-pane-architect-ow-1'),
      );
      await tester.enterText(
        find.descendant(of: architectPane, matching: find.byType(TextField)),
        'port is 8080',
      );
      await tester.tap(
        find.descendant(
          of: architectPane,
          matching: find.byIcon(Icons.arrow_upward),
        ),
      );
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 3),
        keepServerBusyPort: port,
      );
      await tester.runAsync(() => File('$hold.ans').create(recursive: true));
      await pumpForAWhile(
        tester,
        total: const Duration(seconds: 6),
        keepServerBusyPort: port,
      );
      expect(tester.takeException(), isNull);
      expect(inhibitor.acquireCalls, 2, reason: 'the same run resumed once');
      expect(find.text('Auto stopped: waiting for Owner'), findsNothing);
      // The answer's own reply was forwarded once; the blocked one never.
      expect(
        find.descendant(of: builderPane, matching: find.textContaining('proceed now')),
        findsWidgets,
      );
      expect(
        find.descendant(of: builderPane, matching: find.textContaining('Standby')),
        findsNothing,
      );
      expect(timers, hasLength(1), reason: 'no second deadline was armed');
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpForAWhile(tester, total: const Duration(seconds: 1));
    },
  );

  testWidgets('Pause cancels the live wait; a late callback does nothing', (
    tester,
  ) async {
    final hold = '$home/ow-hold2.sentinel';
    addTearDown(() {
      for (final suffix in ['', '.start', '.ans']) {
        final f = File('$hold$suffix');
        if (f.existsSync()) f.deleteSync();
      }
    });
    await writeFake(tester, hold);
    seedPair('architect-ow-2', 'builder-ow-2');
    addTearDown(() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 1)),
      );
    });
    await startRunAndAskQuestion(tester, 'architect-ow-2', hold);
    expect(timers, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('crew-pause')));
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(timers.single.cancelled, isTrue);
    expect(find.text('Paused'), findsOneWidget);
    expect(inhibitor.releaseCalls, 1);
    timers.single.fire();
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Auto stopped: waiting for Owner'), findsNothing);
    expect(inhibitor.releaseCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpForAWhile(tester, total: const Duration(seconds: 1));
  });
}
