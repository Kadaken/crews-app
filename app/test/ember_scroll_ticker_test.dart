// BUILD 44 -- _EmberScrollState (the text-preview glow/scroll wrapper) mixes
// in SingleTickerProviderStateMixin but creates two tickers on the same
// State: one implicitly via AnimationController(vsync: this), and a second
// explicit one via createTicker(...). SingleTickerProviderStateMixin only
// supports one ticker per State ever, so disposing or replacing a rendered
// text preview throws Flutter's "multiple tickers were created" assertion.
//
// This drives the real, public ProjectFilePreviewBody with a real text
// ProjectFileEntry -- never a copied decision function or a standalone
// _EmberScroll instance.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectFileEntry _textEntry(String path) {
  return ProjectFileEntry(
    name: 'readme.md',
    path: path,
    relPath: 'readme.md',
    depth: 0,
    isDir: false,
    size: 0,
    modified: 0,
    isImage: false,
    isText: true,
    gitStatus: '',
  );
}

const _textPreview = ProjectFilePreview(
  file: null,
  content: 'hello world',
  truncated: false,
  maxBytes: 0,
  error: '',
  sha256: '',
);

Widget _textHarness(String path) {
  return MaterialApp(
    home: Scaffold(
      body: ProjectFilePreviewBody(
        file: _textEntry(path),
        preview: _textPreview,
      ),
    ),
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('crews_ember_ticker_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets(
    'the text content still renders through the real production branch',
    (tester) async {
      final path = '${tempDir.path}/readme.md';
      await tester.pumpWidget(_textHarness(path));
      await tester.pump();

      expect(find.textContaining('hello world'), findsOneWidget);
    },
  );

  testWidgets(
    'replacing the text preview with a harmless widget and pumping disposal produces no Flutter exception',
    (tester) async {
      final path = '${tempDir.path}/readme.md';
      await tester.pumpWidget(_textHarness(path));
      await tester.pump();

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pumping long enough for both the glow animation and scroll ticker to run still produces no exception',
    (tester) async {
      final path = '${tempDir.path}/readme.md';
      await tester.pumpWidget(_textHarness(path));

      // Long enough to cover the glow controller's forward (70ms) and
      // reverse (230ms) durations, plus several ticker frames.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a second mount/dispose cycle also stays clean, proving the fix is not order-dependent',
    (tester) async {
      final pathA = '${tempDir.path}/a.md';
      final pathB = '${tempDir.path}/b.md';

      await tester.pumpWidget(_textHarness(pathA));
      await tester.pump();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(_textHarness(pathB));
      await tester.pump();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
