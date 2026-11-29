// BUILD 42: WorkspacePaneFooter is the exact public seam _Workspace's own
// build() method renders through for its permission-prompts/composer
// footer -- this pumps that SAME widget, not a test-only replica, with
// visible sentinel input/permission widgets so a real widget-tree
// assertion (not a source-string search) proves Inspect and the project
// pane never grow a chat composer, while every other pane's existing
// footer column is preserved exactly.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _permissionSentinelKey = ValueKey('sentinel-permission-widget');
const _composerSentinelKey = ValueKey('sentinel-composer-widget');

Widget _sentinelPermissionPrompts() =>
    const SizedBox(key: _permissionSentinelKey, height: 20);
Widget _sentinelComposer() =>
    const SizedBox(key: _composerSentinelKey, height: 40);

Future<void> _pumpFooter(WidgetTester tester, String pane) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WorkspacePaneFooter(
          pane: pane,
          permissionPrompts: _sentinelPermissionPrompts(),
          composer: _sentinelComposer(),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'inspect renders neither the permission prompts nor the composer',
    (tester) async {
      await _pumpFooter(tester, 'inspect');

      expect(find.byKey(_permissionSentinelKey), findsNothing);
      expect(find.byKey(_composerSentinelKey), findsNothing);
    },
  );

  testWidgets('project renders neither the permission prompts nor the composer '
      '(it owns its own composer inside its own pane)', (tester) async {
    await _pumpFooter(tester, 'project');

    expect(find.byKey(_permissionSentinelKey), findsNothing);
    expect(find.byKey(_composerSentinelKey), findsNothing);
  });

  testWidgets(
    'conversation (the default pane) renders both, in the existing order',
    (tester) async {
      await _pumpFooter(tester, 'conversation');

      expect(find.byKey(_permissionSentinelKey), findsOneWidget);
      expect(find.byKey(_composerSentinelKey), findsOneWidget);

      final permissionY = tester
          .getTopLeft(find.byKey(_permissionSentinelKey))
          .dy;
      final composerY = tester.getTopLeft(find.byKey(_composerSentinelKey)).dy;
      expect(
        permissionY,
        lessThan(composerY),
        reason: 'permission prompts must render above the composer',
      );
    },
  );

  for (final pane in [
    'workers',
    'delegate',
    'spawned',
    'artifacts',
    'terminal',
    'memory',
  ]) {
    testWidgets('$pane renders both the permission prompts and the composer', (
      tester,
    ) async {
      await _pumpFooter(tester, pane);

      expect(find.byKey(_permissionSentinelKey), findsOneWidget);
      expect(find.byKey(_composerSentinelKey), findsOneWidget);
    });
  }
}
