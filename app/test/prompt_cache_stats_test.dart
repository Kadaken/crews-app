// BUILD 68: the Usage limits dialog shows the backend's prompt-cache result.
// The UI only formats numbers the backend already computed; it never
// recomputes provider semantics.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> claudeJson() => {
  'status': 'measured',
  'hit_rate': 0.96852876,
  'input_tokens': 57302,
  'cache_creation_tokens': 73801494,
  'cache_read_tokens': 2273007721,
  'eligible_input_tokens': 2346866517,
  'measured_turns': 692,
  'earliest': '2026-06-24T16:23:44.810905-04:00',
  'latest': '2026-09-12T22:45:38.309983-04:00',
  'formula': 'cache_read / (input + cache_creation + cache_read)',
};

void main() {
  test('parses the measured backend result untouched', () {
    final stats = PromptCacheStats.fromJson(claudeJson());
    expect(stats.measured, isTrue);
    expect(stats.cacheReadTokens, 2273007721);
    expect(stats.eligibleInputTokens, 2346866517);
    expect(stats.measuredTurns, 692);
    expect(stats.formula, contains('cache_read'));
  });

  test('a missing or empty result is No measured data, never 0%', () {
    for (final json in <Map<String, dynamic>>[
      {},
      {'status': 'No measured data', 'hit_rate': null, 'measured_turns': 0},
      {'status': 'measured', 'hit_rate': null},
      {'status': 'measured', 'hit_rate': 0.5, 'measured_turns': 0},
    ]) {
      final stats = PromptCacheStats.fromJson(json);
      expect(stats.measured, isFalse, reason: '$json');
      expect(stats.rateLabel, 'No measured data');
    }
  });

  test('formats the rate and the raw counts without recomputing them', () {
    final stats = PromptCacheStats.fromJson(claudeJson());
    expect(stats.rateLabel, '96.9%');
    expect(stats.readLabel, '2,273,007,721');
    expect(stats.eligibleLabel, '2,346,866,517');
    expect(stats.rangeLabel, '2026-06-24 to 2026-09-12');
  });

  testWidgets('the section shows every required fact', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PromptCacheSection(
            stats: PromptCacheStats.fromJson(claudeJson()),
            loading: false,
          ),
        ),
      ),
    );
    expect(find.text('Prompt cache'), findsOneWidget);
    expect(find.textContaining('96.9%'), findsWidgets);
    expect(find.textContaining('2,273,007,721'), findsOneWidget);
    expect(find.textContaining('2,346,866,517'), findsOneWidget);
    expect(find.textContaining('692'), findsOneWidget);
    expect(find.textContaining('2026-06-24'), findsOneWidget);
    expect(find.textContaining('cache_read'), findsOneWidget);
  });

  testWidgets('no data shows the honest label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PromptCacheSection(
            stats: PromptCacheStats.fromJson({}),
            loading: false,
          ),
        ),
      ),
    );
    expect(find.text('Prompt cache'), findsOneWidget);
    expect(find.text('No measured data'), findsOneWidget);
    expect(find.textContaining('0%'), findsNothing);
  });

  test('the dialog reads the backend on open and on its refresh, no timer', () {
    final main = File('lib/main.dart').readAsStringSync();
    final bridge = File('lib/bridge.dart').readAsStringSync();
    expect(bridge, contains("'/cache-stats'"));
    expect(main, contains('onFetchCache'));
    final start = main.indexOf('class UsageLimitsDialogState');
    final end = main.indexOf('class _UsageLimitWindowRow');
    final dialog = main.substring(start, end);
    expect(dialog, contains('_loadCache('));
    expect(dialog, isNot(contains('Timer')));
    expect(dialog, isNot(contains('Ticker')));
  });

  test('promptCacheStats sends the real GET and keeps only its own agent', () async {
    const token = 'test-only-isolated-bridge-token-0123456789abcdef0123456789';
    final tokenDir = Directory.systemTemp.createTempSync('crews-cache-token-');
    final tokenFile = File('${tokenDir.path}/bridge-token');
    await tokenFile.writeAsString(token);
    final paths = <String>[];
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    CrewsBridge? bridge;
    try {
      server.listen((request) async {
        final ok = request.method == 'GET' &&
            request.headers.value('X-Crews-Token') == token;
        if (ok) paths.add(request.uri.path);
        request.response
          ..statusCode = ok ? 200 : 401
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'agents': {
              'claude': {'status': 'measured', 'hit_rate': 0.9, 'measured_turns': 4},
              'codex': {'status': 'measured', 'hit_rate': 0.25, 'measured_turns': 2},
            },
          }));
        await request.response.close();
      });
      bridge = CrewsBridge(port: server.port, tokenPath: tokenFile.path);
      await bridge.loadToken();
      final stats = await bridge.promptCacheStats('codex');
      expect(paths, ['/cache-stats']);
      expect(stats.measured, isTrue);
      expect(stats.hitRate, 0.25);
      expect(stats.measuredTurns, 2);
    } finally {
      bridge?.close();
      await server.close(force: true);
      HttpOverrides.global = previous;
      if (tokenDir.existsSync()) tokenDir.deleteSync(recursive: true);
    }
  });

  Widget dialogFor(Future<PromptCacheStats> Function() fetch) => MaterialApp(
    home: Scaffold(
      body: UsageLimitsDialog(
        session: const CrewsSession(
          id: 's', title: 't', rawAgent: 'codex', agent: 'codex', model: 'm',
          effort: 'e', cwd: '', projectRoot: '', origin: '', updatedAtIso: '',
          contextPercent: 0, compactCount: 0, transcriptLoaded: false,
          turnCount: 0, latestPrompt: '', workerJobId: '',
          workerParentSessionId: '',
        ),
        initialLimits: null,
        initialLoadedAt: null,
        initialLoading: false,
        onRefresh: () async => const UsageLimits(
          agentKey: 'codex', provider: 'p', windows: [], error: ''),
        onFetchBreakdown: (_) async => throw StateError('unused'),
        onFetchCache: fetch,
      ),
    ),
  );

  testWidgets('a failed cache read is unavailable, never No measured data', (tester) async {
    await tester.pumpWidget(dialogFor(() async => throw StateError('bridge down')));
    await tester.pumpAndSettle();
    expect(find.text('Cache measurement unavailable'), findsOneWidget);
    expect(find.text('No measured data'), findsNothing);
  });

  testWidgets('a backend No measured data answer still says exactly that', (tester) async {
    await tester.pumpWidget(dialogFor(
      () async => PromptCacheStats.fromJson({'status': 'No measured data'}),
    ));
    await tester.pumpAndSettle();
    expect(find.text('No measured data'), findsOneWidget);
    expect(find.text('Cache measurement unavailable'), findsNothing);
  });

  testWidgets('refresh clears the error when a new request begins and follows its result', (tester) async {
    var calls = 0;
    final second = Completer<PromptCacheStats>();
    await tester.pumpWidget(dialogFor(() {
      calls++;
      if (calls == 1) return Future.error(StateError('down'));
      return second.future;
    }));
    await tester.pumpAndSettle();
    expect(find.text('Cache measurement unavailable'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh limits'));
    await tester.pump();
    expect(find.text('Cache measurement unavailable'), findsNothing);
    expect(find.text('Measuring...'), findsOneWidget);
    second.complete(PromptCacheStats.fromJson(
      {'status': 'measured', 'hit_rate': 0.5, 'measured_turns': 3},
    ));
    await tester.pumpAndSettle();
    expect(find.text('50.0%'), findsOneWidget);
    expect(find.text('Cache measurement unavailable'), findsNothing);
  });
}
