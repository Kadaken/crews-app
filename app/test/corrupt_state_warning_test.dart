// BUILD 32 (L4) — corrupt-state warnings: production parser + real banner.
//
// Exercises SessionListResult.fromJson() (the production session-index
// parser used by CrewsBridge.sessionList()) and the real rendered
// CorruptStateWarningBanner used in the main shell -- never a
// source-string assertion, never a fake reimplementation of either.
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _singularWarning =
    'Crews could not read some saved data and kept 1 recovery copy. A '
    'recovery copy keeps the unreadable file unchanged in your Crews data '
    'folder, under Options > Your data > Open folder. Crews has not '
    'deleted that saved data. Your other saved data was left alone.';
const _pluralWarning =
    'Crews could not read some saved data and kept 3 recovery copies. A '
    'recovery copy keeps the unreadable file unchanged in your Crews data '
    'folder, under Options > Your data > Open folder. Crews has not '
    'deleted that saved data. Your other saved data was left alone.';
const _preservationFailedWarning =
    'Crews found damaged saved data but could not make a recovery copy, so '
    'it will not overwrite the damaged file. Your other saved data was '
    'left alone.';

void main() {
  group('SessionListResult.fromJson (production session-index parser)', () {
    test('parses sessions and a singular corruption warning', () {
      final result = SessionListResult.fromJson({
        'ok': true,
        'sessions': [
          {
            'id': 'good-1',
            'title': 'Good One',
            'agent': 'claude',
            'cwd': '/tmp/project',
          },
        ],
        'corrupt_state_warnings': [_singularWarning],
      });

      expect(result.sessions.map((s) => s.id), ['good-1']);
      expect(result.corruptStateWarnings, [_singularWarning]);
    });

    test('parses a plural corruption warning', () {
      final result = SessionListResult.fromJson({
        'sessions': [],
        'corrupt_state_warnings': [_pluralWarning],
      });

      expect(result.corruptStateWarnings, [_pluralWarning]);
    });

    test('parses a preservation-failed warning', () {
      final result = SessionListResult.fromJson({
        'sessions': [],
        'corrupt_state_warnings': [_preservationFailedWarning],
      });

      expect(result.corruptStateWarnings, [_preservationFailedWarning]);
    });

    test(
      'parses both a recovery-count warning and a failure warning together',
      () {
        final result = SessionListResult.fromJson({
          'sessions': [],
          'corrupt_state_warnings': [
            _singularWarning,
            _preservationFailedWarning,
          ],
        });

        expect(result.corruptStateWarnings, [
          _singularWarning,
          _preservationFailedWarning,
        ]);
      },
    );

    test('a malformed response degrades to empty lists and never throws', () {
      final result = SessionListResult.fromJson({
        'sessions': 'not a list',
        'corrupt_state_warnings': [42, null, '   '],
      });

      expect(result.sessions, isEmpty);
      expect(result.corruptStateWarnings, isEmpty);
    });

    test(
      'an arbitrary, untrusted backend string is discarded, never rendered as a warning',
      () {
        // The decisive fix over `b1833ff`: that version let ANY string in
        // corrupt_state_warnings survive straight through to the banner,
        // including a raw HTTP/JSON error carrying a path. Only the two
        // fixed, approved warning shapes may ever reach the UI.
        final result = SessionListResult.fromJson({
          'sessions': [],
          'corrupt_state_warnings': [
            'GET /sessions failed 500: Traceback (most recent call last): '
                '/home/example/x.py line 12',
          ],
        });

        expect(result.corruptStateWarnings, isEmpty);
      },
    );

    test(
      'the approved fixed singular, plural and failure warnings still parse through',
      () {
        final result = SessionListResult.fromJson({
          'sessions': [],
          'corrupt_state_warnings': [
            _singularWarning,
            _pluralWarning,
            _preservationFailedWarning,
          ],
        });

        expect(result.corruptStateWarnings, [
          _singularWarning,
          _pluralWarning,
          _preservationFailedWarning,
        ]);
      },
    );

    test(
      'isTrustedCorruptStateWarning accepts only the two approved shapes',
      () {
        expect(isTrustedCorruptStateWarning(_singularWarning), isTrue);
        expect(isTrustedCorruptStateWarning(_pluralWarning), isTrue);
        expect(
          isTrustedCorruptStateWarning(_preservationFailedWarning),
          isTrue,
        );
        expect(
          isTrustedCorruptStateWarning('GET /sessions failed 500: boom'),
          isFalse,
        );
        expect(
          isTrustedCorruptStateWarning('$_singularWarning extra trailing text'),
          isFalse,
        );
      },
    );

    test('an absent warning list parses to an empty list, not null', () {
      final result = SessionListResult.fromJson({'sessions': []});
      expect(result.corruptStateWarnings, isEmpty);
    });
  });

  group('CorruptStateWarningBanner (the real rendered persistent warning)', () {
    testWidgets(
      'renders singular wording with no leaked HTTP/JSON/path/secret content',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: CorruptStateWarningBanner(warnings: [_singularWarning]),
            ),
          ),
        );

        final text = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('crews-corrupt-state-warning-0')),
            matching: find.byType(Text),
          ),
        );
        _assertNoLeakedContent(text.data ?? '');
        expect(text.data, _singularWarning);
      },
    );

    testWidgets('renders plural wording distinctly from singular', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CorruptStateWarningBanner(warnings: [_pluralWarning]),
          ),
        ),
      );

      expect(find.text(_pluralWarning), findsOneWidget);
      expect(find.text(_singularWarning), findsNothing);
    });

    testWidgets('renders preservation-failed wording', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CorruptStateWarningBanner(
              warnings: [_preservationFailedWarning],
            ),
          ),
        ),
      );

      expect(find.text(_preservationFailedWarning), findsOneWidget);
    });

    testWidgets('an empty warning list renders no gap', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: CorruptStateWarningBanner(warnings: [])),
        ),
      );

      final size = tester.getSize(find.byType(CorruptStateWarningBanner));
      expect(size.height, 0);
      expect(size.width, 0);
    });

    testWidgets(
      'the warning remains rendered across an ordinary shell/status rebuild',
      (tester) async {
        await tester.pumpWidget(
          _RebuildingShellHarness(warnings: [_singularWarning]),
        );

        expect(find.text(_singularWarning), findsOneWidget);
        expect(find.text('Connected'), findsOneWidget);

        // An ordinary status/shell rebuild -- nothing to do with the warning
        // itself -- must not make it disappear.
        await tester.tap(find.byKey(const ValueKey('rebuild-trigger')));
        await tester.pump();

        expect(find.text('Reconnecting'), findsOneWidget);
        expect(find.text(_singularWarning), findsOneWidget);
      },
    );

    testWidgets(
      'good content and controls beneath the banner remain enabled and tappable',
      (tester) async {
        var tapped = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const CorruptStateWarningBanner(warnings: [_singularWarning]),
                  ElevatedButton(
                    key: const ValueKey('below-banner-button'),
                    onPressed: () => tapped++,
                    child: const Text('Send'),
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('below-banner-button')));
        await tester.pump();

        expect(tapped, 1);
      },
    );
  });

  group('SessionListResult.recoveryNoticeId (production parser)', () {
    test('a valid 64-hex identity parses through', () {
      final id = 'a' * 64;
      final result = SessionListResult.fromJson({
        'sessions': [],
        'corrupt_state_warnings': [_singularWarning],
        'corrupt_state_recovery_notice_id': id,
      });

      expect(result.recoveryNoticeId, id);
    });

    test('a missing identity parses to the empty string', () {
      final result = SessionListResult.fromJson({
        'sessions': [],
        'corrupt_state_warnings': [_singularWarning],
      });

      expect(result.recoveryNoticeId, '');
    });

    test('a malformed identity is treated as absent, never passed through', () {
      final result = SessionListResult.fromJson({
        'sessions': [],
        'corrupt_state_warnings': [_singularWarning],
        'corrupt_state_recovery_notice_id': 'not-hex-at-all',
      });

      expect(result.recoveryNoticeId, '');
    });
  });

  group('BUILD 41: the preserved-copy notice explains itself', () {
    test('the summary names what happened, what a recovery copy is, where '
        'to find it, and the preservation guarantee -- without claiming '
        'restoration or completeness', () {
      expect(_singularWarning, contains('could not read some saved data'));
      expect(_singularWarning, contains('kept 1 recovery copy'));
      expect(
        _singularWarning,
        contains(
          'A recovery copy keeps the unreadable file unchanged in your '
          'Crews data folder',
        ),
      );
      expect(_singularWarning, contains('Options > Your data > Open folder'));
      expect(
        _singularWarning,
        contains('Crews has not deleted that saved data'),
      );
      expect(
        _singularWarning,
        contains('Your other saved data was left alone'),
      );
      // Never a stronger claim than "preserved" -- no restoration, no
      // unconditional "nothing was lost" promise.
      expect(_singularWarning, isNot(contains('restored')));
      expect(_singularWarning, isNot(contains('nothing was lost')));
      expect(_singularWarning, isNot(contains('recovered')));
    });

    testWidgets('the real banner renders the explanation and location route', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CorruptStateWarningBanner(warnings: [_singularWarning]),
          ),
        ),
      );

      expect(
        find.textContaining('Options > Your data > Open folder'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Crews has not deleted that saved data'),
        findsOneWidget,
      );
    });

    test(
      'the preservation-failure warning still carries no preserved-data claim',
      () {
        expect(_preservationFailedWarning, isNot(contains('kept')));
        expect(
          _preservationFailedWarning,
          contains('could not make a recovery'),
        );
      },
    );
  });

  group('CorruptStateWarningBanner Dismiss recovery notice (real button)', () {
    testWidgets(
      'the button exists only when a notice id and callback are present, '
      'and sends the shown identity exactly once',
      (tester) async {
        final sent = <String>[];
        final noticeId = 'b' * 64;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CorruptStateWarningBanner(
                warnings: [_singularWarning],
                recoveryNoticeId: noticeId,
                onDismissRecoveryNotice: (id) async {
                  sent.add(id);
                  return true;
                },
              ),
            ),
          ),
        );

        expect(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        );
        await tester.pumpAndSettle();

        expect(sent, [noticeId]);
      },
    );

    testWidgets('absence of a notice id offers no misleading dismiss button', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CorruptStateWarningBanner(
              warnings: [_singularWarning],
              onDismissRecoveryNotice: (id) async => true,
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        findsNothing,
      );
    });

    testWidgets(
      'a successful response/index refresh removes the preserved-copy '
      'notice text, never counted as removed on callback invocation alone',
      (tester) async {
        await tester.pumpWidget(
          _DismissOwnershipHarness(
            initialWarnings: [_singularWarning],
            initialNoticeId: 'c' * 64,
            dismissSucceeds: true,
          ),
        );

        expect(find.text(_singularWarning), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        );
        // The button press alone (before the awaited refresh completes)
        // must not be treated as removal.
        await tester.pump();
        expect(find.text(_singularWarning), findsOneWidget);

        await tester.pumpAndSettle();
        expect(find.text(_singularWarning), findsNothing);
      },
    );

    testWidgets('a failed acknowledgment leaves the notice visible', (
      tester,
    ) async {
      await tester.pumpWidget(
        _DismissOwnershipHarness(
          initialWarnings: [_singularWarning],
          initialNoticeId: 'd' * 64,
          dismissSucceeds: false,
        ),
      );

      await tester.tap(
        find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
      );
      await tester.pumpAndSettle();

      expect(find.text(_singularWarning), findsOneWidget);
      expect(
        find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        findsOneWidget,
      );
    });

    testWidgets(
      'a new identity (genuinely new corruption) reappears with its own '
      'dismiss button after a prior dismissal',
      (tester) async {
        var noticeId = 'e' * 64;
        final sent = <String>[];
        late StateSetter setOuterState;
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              setOuterState = setState;
              return MaterialApp(
                home: Scaffold(
                  body: CorruptStateWarningBanner(
                    warnings: [_singularWarning],
                    recoveryNoticeId: noticeId,
                    onDismissRecoveryNotice: (id) async {
                      sent.add(id);
                      setOuterState(() => noticeId = '');
                      return true;
                    },
                  ),
                ),
              );
            },
          ),
        );

        await tester.tap(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
          findsNothing,
        );

        // A genuinely new copy arrives with a DIFFERENT identity.
        setOuterState(() => noticeId = 'f' * 64);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        );
        await tester.pumpAndSettle();
        expect(sent, ['e' * 64, 'f' * 64]);
      },
    );

    testWidgets(
      'the preservation-failure warning survives dismissal of the copy notice',
      (tester) async {
        await tester.pumpWidget(
          _DismissOwnershipHarness(
            initialWarnings: [_singularWarning, _preservationFailedWarning],
            initialNoticeId: '1' * 64,
            dismissSucceeds: true,
          ),
        );

        await tester.tap(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
        );
        await tester.pumpAndSettle();

        expect(find.text(_singularWarning), findsNothing);
        expect(find.text(_preservationFailedWarning), findsOneWidget);
        // The unresolved failure warning never grows its own dismiss
        // button -- it has no acknowledgment path at all.
        expect(
          find.byKey(const ValueKey('crews-dismiss-recovery-notice')),
          findsNothing,
        );
      },
    );
  });

  test(
    'the real CrewsBridge.acknowledgeRecoveryNotice reaches an isolated '
    'loopback oracle with the exact identity, over normal authenticated POST',
    () async {
      const expectedToken =
          'test-only-isolated-bridge-token-0123456789abcdef0123456789';
      // The mounted crew tests own the environment port and token file.
      final tokenDir = await Directory.systemTemp.createTemp('crews-recovery-');
      addTearDown(() => tokenDir.delete(recursive: true));
      final tokenFile = File('${tokenDir.path}/bridge-token');
      await tokenFile.writeAsString(expectedToken);

      var requestCount = 0;
      var authorizedCount = 0;
      final noticeId = 'a1' * 32;

      // This file also uses testWidgets(), which installs a binding-wide
      // HttpOverrides that makes every HttpClient return a fake 400 --
      // real network use needs it lifted for just this test.
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      CrewsBridge? bridge;
      try {
        server.listen((request) async {
          requestCount++;
          final token = request.headers.value('X-Crews-Token');
          final body = jsonDecode(await utf8.decodeStream(request));
          if (request.method == 'POST' &&
              request.uri.path == '/state/recovery/seen' &&
              token == expectedToken &&
              body is Map &&
              body['notice_id'] == noticeId) {
            authorizedCount++;
            request.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'ok': true}));
          } else {
            request.response.statusCode = 401;
          }
          await request.response.close();
        });

        bridge = CrewsBridge(port: server.port, tokenPath: tokenFile.path);
        await bridge.loadToken();
        await bridge.acknowledgeRecoveryNotice(noticeId);

        expect(requestCount, 1);
        expect(authorizedCount, 1);
      } finally {
        bridge?.close();
        await server.close(force: true);
        HttpOverrides.global = previousOverrides;
      }
    },
  );
}

void _assertNoLeakedContent(String text) {
  expect(text, isNot(contains('Exception')));
  expect(text, isNot(contains('Traceback')));
  expect(text, isNot(contains('/home')));
  expect(text, isNot(contains('http')));
  expect(text, isNot(contains('json.decoder')));
}

class _RebuildingShellHarness extends StatefulWidget {
  const _RebuildingShellHarness({required this.warnings});

  final List<String> warnings;

  @override
  State<_RebuildingShellHarness> createState() =>
      _RebuildingShellHarnessState();
}

class _RebuildingShellHarnessState extends State<_RebuildingShellHarness> {
  String _status = 'Connected';

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            Text(_status),
            CorruptStateWarningBanner(warnings: widget.warnings),
            ElevatedButton(
              key: const ValueKey('rebuild-trigger'),
              onPressed: () => setState(() => _status = 'Reconnecting'),
              child: const Text('trigger'),
            ),
          ],
        ),
      ),
    );
  }
}

// BUILD 41: a small stateful ownership harness standing in for the real
// shell's _loadSessionIndex()/_dismissRecoveryNotice() pair -- it only
// updates its own `warnings`/`recoveryNoticeId` state AFTER the (awaited)
// acknowledgment "network" call resolves, exactly like the production
// `_dismissRecoveryNotice`, which never optimistically clears the notice
// and always re-reads the real session index afterward.
class _DismissOwnershipHarness extends StatefulWidget {
  const _DismissOwnershipHarness({
    required this.initialWarnings,
    required this.initialNoticeId,
    required this.dismissSucceeds,
  });

  final List<String> initialWarnings;
  final String initialNoticeId;
  final bool dismissSucceeds;

  @override
  State<_DismissOwnershipHarness> createState() =>
      _DismissOwnershipHarnessState();
}

class _DismissOwnershipHarnessState extends State<_DismissOwnershipHarness> {
  late List<String> _warnings = widget.initialWarnings;
  late String _noticeId = widget.initialNoticeId;

  Future<bool> _dismiss(String noticeId) async {
    // A real network round trip: without this, the "not removed before
    // the refresh completes" assertion would be meaningless -- everything
    // would resolve within a single pump().
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (!widget.dismissSucceeds) return false;
    // Simulates the real _loadSessionIndex() refresh after a successful
    // acknowledgment: the backend no longer reports the copy notice.
    setState(() {
      _warnings = _warnings
          .where((w) => !w.startsWith('Crews could not read some saved data'))
          .toList();
      _noticeId = '';
    });
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: CorruptStateWarningBanner(
          warnings: _warnings,
          recoveryNoticeId: _noticeId,
          onDismissRecoveryNotice: _dismiss,
        ),
      ),
    );
  }
}
