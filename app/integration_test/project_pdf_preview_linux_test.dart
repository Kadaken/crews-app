// BUILD 43 continuation -- the real native pdfium load/rejection oracle that
// a plain `flutter test` cannot complete on this toolchain (pdfium_dart's
// Linux/Flutter loader needs a real app binary directory, not the
// `flutter_tester` host). Runs as an offline Linux desktop integration test
// instead: real file, real PdfViewer.file, real native pdfium calls,
// through the public production ProjectFilePreviewBody -- never copied
// routing logic and never a manually invoked callback.
//
// IMPORTANT, honestly stated: pdfrx's own onDocumentLoadFinished(true) is
// gated behind a real page-image render completing first (its own source
// comment: "FIXME: This is a temporary workaround to wait until the initial
// page is loaded."). That render does not complete in this environment --
// confirmed under both `flutter test -d linux` and `flutter run -d linux`
// (a live app, not just the test harness), with and without
// LIBGL_ALWAYS_SOFTWARE=1, all under Xvfb with no physical window. This is
// a pdfrx/rendering-pipeline limitation in this headless environment, not
// an Crews production defect -- the real native document PARSE (confirmed
// by pdfrx's own "PdfDocument initial load ... ms" log line) completes
// every time. So this file proves the real native parse succeeding for a
// valid PDF and the real native parse being rejected for a corrupt one,
// directly off pdfrx's own PdfDocumentListenable, WITHOUT waiting for the
// page-render-gated success callback. Crews's exact onPdfDocumentLoadFinished
// wiring and its fixed user-facing failure text are covered for real in the
// ordinary widget test (test/project_pdf_preview_test.dart) instead; the
// error path there does not depend on this page-render gate, since a
// document error is available immediately.
//
// The page-render-gated production SUCCESS callback was NOT observed to
// fire in this headless environment. That remains queued for the batched
// owner-visible rerun. The FAILURE path does not depend on that render
// gate: the corrupt-PDF case below pumps the real production widget off a
// real native rejection (never invoking errorBannerBuilder or the callback
// by hand) and asserts the actual rendered fixed text, the absence of the
// raw diagnostic/path, and that Crews's failure seam reports false exactly
// once.
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';

// A well-known minimal single-page "Hello World" PDF, generated fresh into a
// temp file per case -- never a committed binary fixture.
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

ProjectFileEntry _entry({required String name, required String path}) {
  return ProjectFileEntry(
    name: name,
    path: path,
    relPath: name,
    depth: 0,
    isDir: false,
    size: 0,
    modified: 0,
    isImage: false,
    isText: false,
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

/// Bounded wait for a real native async event on pdfrx's own document
/// listenable. A hang is a failed test, not an indefinite wait.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out after $timeout waiting for the real native pdfium event');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync(
      'crews_pdf_linux_integration_',
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets('a real valid PDF actually parses through real pdfium on Linux', (
    tester,
  ) async {
    final path = '${tempDir.path}/valid.pdf';
    File(path).writeAsStringSync(_minimalValidPdf);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectFilePreviewBody(
            file: _entry(name: 'valid.pdf', path: path),
            preview: _emptyPreview,
          ),
        ),
      ),
    );
    await tester.pump();

    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
    final listenable = viewer.documentRef.resolveListenable();

    await _pumpUntil(
      tester,
      () => listenable.document != null || listenable.error != null,
    );

    expect(
      listenable.error,
      isNull,
      reason: 'a genuinely valid PDF must not be rejected by real pdfium',
    );
    expect(
      listenable.document,
      isNotNull,
      reason: 'real pdfium must actually parse a genuinely valid PDF',
    );
  });

  testWidgets(
    'a real corrupt PDF is rejected by real pdfium and the production widget renders Crews\'s exact fixed failure text, hiding the raw diagnostic and path, reporting failure exactly once',
    (tester) async {
      final path = '${tempDir.path}/corrupt.pdf';
      File(path).writeAsBytesSync(
        utf8.encode('this is not a valid PDF document at all'),
      );
      final results = <bool>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectFilePreviewBody(
              file: _entry(name: 'corrupt.pdf', path: path),
              preview: _emptyPreview,
              onPdfDocumentLoadFinished: results.add,
            ),
          ),
        ),
      );
      await tester.pump();

      final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer));
      final listenable = viewer.documentRef.resolveListenable();

      // Real native pdfium rejection first -- never invoked by hand.
      await _pumpUntil(tester, () => listenable.error != null);
      expect(
        listenable.error,
        isNotNull,
        reason: 'a genuinely corrupt PDF must be rejected by real pdfium',
      );
      expect(listenable.document, isNull);

      // Let the production widget actually rebuild and render off that
      // real rejection -- errorBannerBuilder is never invoked by hand here.
      await _pumpUntil(tester, () => results.isNotEmpty);
      await tester.pumpAndSettle();

      expect(
        results,
        [false],
        reason:
            'the production failure seam must report false exactly once from the real error surface',
      );
      expect(
        find.text('PDF preview failed'),
        findsOneWidget,
        reason: 'Crews\'s fixed failure title must actually render',
      );
      expect(
        find.text('Crews could not open this PDF inside the project viewer.'),
        findsOneWidget,
        reason: 'Crews\'s fixed failure detail must actually render',
      );
      expect(
        find.textContaining(path),
        findsNothing,
        reason: 'the absolute temp file path must never be visible',
      );
      expect(
        find.textContaining(tempDir.path),
        findsNothing,
        reason: 'the temp directory must never be visible',
      );
      expect(find.textContaining('Exception'), findsNothing);
      expect(find.textContaining('PdfException'), findsNothing);
      expect(find.textContaining('FormatException'), findsNothing);
      expect(
        find.textContaining(listenable.error.toString()),
        findsNothing,
        reason: 'the raw native error object must never be visible',
      );
    },
  );
}
