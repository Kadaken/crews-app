// BUILD 43 (TEST 7 step 6) -- selecting a project .pdf file used to reach
// the generic "Preview unavailable" card instead of an embedded renderer.
// Exercises the real production ProjectFilePreviewBody widget directly
// (never a copied decision function).
//
// This file covers only: routing to the real PdfViewer, path-based keying,
// the fixed loading/error builder wiring, the non-PDF fallback, and the
// image branch. The real native pdfium load/error oracle is NOT attempted
// here -- per Architect direction (2026-09-16, blocker 63), that proof is
// deferred to a dedicated offline Linux integration test in a later build,
// not represented by invoking pdfrx's callbacks by hand. The text-preview
// branch's disposal is also deferred: the existing `_EmberScrollState`
// ticker defect (unrelated to PDF, found while writing this file) is its
// own build; disposing that widget here would just fail on that
// pre-existing bug instead of proving anything about the PDF viewer.
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

// A well-known minimal single-page "Hello World" PDF (plain ASCII, no
// binary marker needed for pdfium to accept it). Small enough to inline,
// generated fresh into a temp file per test -- never a committed binary
// fixture.
const _minimalValidPdf = '''
%PDF-1.1
1 0 obj
  << /Type /Catalog
     /Pages 2 0 R
  >>
endobj

2 0 obj
  << /Type /Pages
     /Kids [3 0 R]
     /Count 1
     /MediaBox [0 0 300 144]
  >>
endobj

3 0 obj
  <<  /Type /Page
      /Parent 2 0 R
      /Resources
       << /Font
           << /F1
               << /Type /Font
                  /Subtype /Type1
                  /BaseFont /Times-Roman
               >>
           >>
       >>
      /Contents 4 0 R
  >>
endobj

4 0 obj
  << /Length 55 >>
stream
  BT
    /F1 18 Tf
    0 0 Td
    (Hello World) Tj
  ET
endstream
endobj

xref
0 5
0000000000 65535 f
0000000018 00000 n
0000000077 00000 n
0000000178 00000 n
0000000457 00000 n
trailer
  <<  /Root 1 0 R
      /Size 5
  >>
startxref
565
%%EOF
''';

// A 1x1 transparent PNG, small enough to inline as base64 -- used only to
// prove the existing image branch is unaffected.
final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY'
  '42YAAAAASUVORK5CYII=',
);

ProjectFileEntry _entry({
  required String name,
  required String path,
  bool isImage = false,
  bool isText = false,
}) {
  return ProjectFileEntry(
    name: name,
    path: path,
    relPath: name,
    depth: 0,
    isDir: false,
    size: 0,
    modified: 0,
    isImage: isImage,
    isText: isText,
    gitStatus: '',
  );
}

const _emptyPreview = ProjectFilePreview(
  file: null,
  content: '',
  truncated: false,
  maxBytes: 0,
  error: '',
  sha256: '',
);

Widget _harness(ProjectFileEntry file, ProjectFilePreview preview) {
  return MaterialApp(
    home: Scaffold(
      body: ProjectFilePreviewBody(file: file, preview: preview),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // pdfrx (via pdfium_flutter) asks path_provider for a temp/cache
  // directory. A plain `flutter test` never wires up real platform
  // channels, so the real system temp directory is served here instead
  // -- this is infrastructure to let the REAL package run, not a
  // simulation of its PDF-loading behaviour.
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathProviderChannel, (call) async {
        switch (call.method) {
          case 'getTemporaryDirectory':
          case 'getApplicationSupportDirectory':
          case 'getApplicationDocumentsDirectory':
          case 'getLibraryDirectory':
            return Directory.systemTemp.path;
          default:
            return null;
        }
      });

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('crews_pdf_preview_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets(
    'a .pdf file that is neither text nor image creates the real PdfViewer, not Preview unavailable',
    (tester) async {
      final path = '${tempDir.path}/sample.pdf';
      File(path).writeAsStringSync(_minimalValidPdf);
      final entry = _entry(name: 'sample.pdf', path: path);

      await tester.pumpWidget(_harness(entry, _emptyPreview));
      await tester.pump();

      expect(find.byType(PdfViewer), findsOneWidget);
      expect(find.text('Preview unavailable'), findsNothing);
    },
  );

  testWidgets(
    'the PDF viewer is wired with Crews\'s fixed loading and error builders and the document-loaded callback, without invoking a native load',
    (tester) async {
      final path = '${tempDir.path}/valid.pdf';
      File(path).writeAsStringSync(_minimalValidPdf);
      final entry = _entry(name: 'valid.pdf', path: path);
      final results = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectFilePreviewBody(
              file: entry,
              preview: _emptyPreview,
              onPdfDocumentLoadFinished: results.add,
            ),
          ),
        ),
      );
      await tester.pump();

      final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
      expect(viewer.params.loadingBannerBuilder, isNotNull);
      expect(viewer.params.errorBannerBuilder, isNotNull);
      expect(viewer.params.onDocumentLoadFinished, isNotNull);
      expect(
        results,
        isEmpty,
        reason: 'no callback should fire without a real load',
      );
    },
  );

  testWidgets(
    'two different PDF paths produce different keyed viewer instances/document references',
    (tester) async {
      final pathA = '${tempDir.path}/a.pdf';
      final pathB = '${tempDir.path}/b.pdf';
      File(pathA).writeAsStringSync(_minimalValidPdf);
      File(pathB).writeAsStringSync(_minimalValidPdf);
      final entryA = _entry(name: 'a.pdf', path: pathA);
      final entryB = _entry(name: 'b.pdf', path: pathB);

      await tester.pumpWidget(_harness(entryA, _emptyPreview));
      await tester.pump();
      final viewerA = tester.widget<PdfViewer>(find.byType(PdfViewer));

      await tester.pumpWidget(_harness(entryB, _emptyPreview));
      await tester.pump();
      final viewerB = tester.widget<PdfViewer>(find.byType(PdfViewer));

      // Different keys mean a path switch can never reuse the previous
      // widget state or document reference -- no stale-document reuse.
      expect(viewerA.key, isNot(equals(viewerB.key)));
      expect(viewerA.documentRef.key, isNot(equals(viewerB.documentRef.key)));
    },
  );

  testWidgets(
    'a non-PDF unsupported file still shows the existing generic card',
    (tester) async {
      final entry = _entry(
        name: 'notes.xyz',
        path: '${tempDir.path}/notes.xyz',
      );

      await tester.pumpWidget(_harness(entry, _emptyPreview));
      await tester.pump();

      expect(find.text('Preview unavailable'), findsOneWidget);
      expect(find.byType(PdfViewer), findsNothing);
    },
  );

  testWidgets(
    'the text preview branch retains its existing behaviour and disposes cleanly',
    (tester) async {
      final entry = _entry(
        name: 'readme.md',
        path: '${tempDir.path}/readme.md',
        isText: true,
      );
      const preview = ProjectFilePreview(
        file: null,
        content: 'hello world',
        truncated: false,
        maxBytes: 0,
        error: '',
        sha256: '',
      );

      await tester.pumpWidget(_harness(entry, preview));
      await tester.pump();

      expect(find.textContaining('hello world'), findsOneWidget);
      expect(find.byType(PdfViewer), findsNothing);

      // BUILD 44 fixed the pre-existing _EmberScrollState double-ticker
      // disposal crash; this now safely tears down without the assertion
      // that build 44's own focused test covers in full.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the image preview branch retains its existing behaviour', (
    tester,
  ) async {
    final imagePath = '${tempDir.path}/pixel.png';
    File(imagePath).writeAsBytesSync(_onePixelPng);
    final entry = _entry(name: 'pixel.png', path: imagePath, isImage: true);

    await tester.pumpWidget(_harness(entry, _emptyPreview));
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(PdfViewer), findsNothing);
  });
}
