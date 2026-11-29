import 'package:crews_app/code_highlight.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps file extensions to highlight languages', () {
    expect(highlightLanguageForPath('backend/app/seat_packs.py'), 'python');
    expect(highlightLanguageForPath('lib/main.dart'), 'dart');
    expect(highlightLanguageForPath('src/App.tsx'), 'typescript');
    expect(highlightLanguageForPath('config.yaml'), 'yaml');
    expect(highlightLanguageForPath('scripts/deploy.sh'), 'bash');
    expect(highlightLanguageForPath('README.md'), 'markdown');
    // GDScript has no grammar in the package — python is the closest match.
    expect(highlightLanguageForPath('player.gd'), 'python');
    expect(highlightLanguageForPath('scene.tscn'), 'xml');
    expect(highlightLanguageForPath('Dockerfile'), 'dockerfile');
    // Unknown → plain text, never a crash.
    expect(highlightLanguageForPath('binary.bin'), isNull);
    expect(highlightLanguageForPath('noext'), isNull);
  });

  test('python source gets distinct keyword/string/comment colors', () {
    const source =
        'import re\n'
        '# a comment line\n'
        'FACT_LINE_RE = re.compile(r"^- (.*)")\n'
        'def grade(line):\n'
        '    return "ok" if line else None\n';
    final span = highlightedCodeSpan(source, 'python');

    final colors = <Color>{};
    var sawItalicComment = false;
    span.visitChildren((child) {
      if (child is TextSpan && child.style != null) {
        final style = child.style!;
        if (style.color != null) colors.add(style.color!);
        if (style.fontStyle == FontStyle.italic) sawItalicComment = true;
      }
      return true;
    });

    // At least keyword + string + comment coloring happened — a flat
    // single-color result means highlighting silently did nothing.
    expect(
      colors.length,
      greaterThanOrEqualTo(3),
      reason: 'expected multiple distinct token colors, got $colors',
    );
    expect(sawItalicComment, isTrue, reason: 'comments should render italic');
  });

  test('highlighting never loses a character of the file', () {
    const source = 'def f(x):\n    return {"a": x * 2}  # doubling\n';
    final span = highlightedCodeSpan(source, 'python');
    expect(spanPlainText(span), source);
  });

  test('unknown language and parse failures fall back to plain text', () {
    const source = 'just some plain text';
    expect(spanPlainText(highlightedCodeSpan(source, null)), source);
    expect(
      spanPlainText(highlightedCodeSpan(source, 'not-a-language')),
      source,
    );
  });
}
