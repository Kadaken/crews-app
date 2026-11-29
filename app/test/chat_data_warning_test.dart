// BUILD 16 (Section I): the app must say, at the point where a person
// types or pastes, that chat content is stored locally and sent to the
// selected provider. These tests render real widgets and assert real
// visible output -- never a source string or a callback.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:crews_app/project_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _exactSentence = ChatDataWarning.message;

void main() {
  testWidgets(
    'the shared composer shows the exact stored-and-sent warning in a '
    'realistic desktop shell',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('chat-data-warning-boot'),
      );
      addTearDown(() => dir!.delete(recursive: true));
      final bootState = UiBootState(path: '${dir!.path}/ui-boot-state.json');

      await tester.pumpWidget(
        MaterialApp(home: WorkbenchShell(bootState: bootState)),
      );
      await tester.pump();

      final warningFinder = find.byKey(const ValueKey('composer-data-warning'));
      expect(
        warningFinder,
        findsWidgets,
        reason: 'the shared _Composer must render ChatDataWarning',
      );

      // The exact sentence must be a real Text descendant -- not only a
      // tooltip or a semantics label standing in for it.
      final textFinder = find.descendant(
        of: warningFinder.first,
        matching: find.text(_exactSentence),
      );
      expect(textFinder, findsOneWidget);
    },
  );

  testWidgets(
    'the warning widget alone survives a narrow composer width without '
    'clipping or overflow',
    (tester) async {
      // A pathologically narrow width -- well below any real composer --
      // to prove the sentence wraps rather than clips or overflows.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SizedBox(width: 140, child: ChatDataWarning())),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(_exactSentence), findsOneWidget);
    },
  );

  testWidgets(
    'the warning is a rendered Text, not merely a tooltip or semantics label',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ChatDataWarning())),
      );
      await tester.pump();

      final textWidgets = tester
          .widgetList<Text>(find.byType(Text))
          .where((widget) => widget.data == _exactSentence);
      expect(
        textWidgets,
        isNotEmpty,
        reason: 'the exact sentence must render as a Text widget on screen',
      );
    },
  );
}
