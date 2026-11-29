// Syntax highlighting for the project file preview (v3.9.1).
//
// Owner: "in antigravity we were able to see the actual real code ... and
// none of it is color coded". Uses the `highlight` package (the Dart port of
// highlight.js) for PARSING only — rendering stays a plain TextSpan tree so
// the preview keeps using SelectableText and the app's own palette.
//
// Pure functions, no widgets: unit-testable without a widget tree.

import 'package:flutter/painting.dart';
import 'package:highlight/highlight.dart' show highlight, Node;

// Crews terminal palette, matched to the chat renderer: cyan for structure,
// orange for strings/code, phosphor green for names, muted slate for
// comments.
const _kwColor = Color(0xFF6EE7F9); // keywords / built-ins / types
const _strColor = Color(0xFFFFB86C); // strings / regexes
const _numColor = Color(0xFFB5F49C); // numbers / literals
const _nameColor = Color(0xFF7CFC9C); // function & class names, md headings
const _commentColor = Color(0xFF6B7F90); // comments / quotes
const _metaColor = Color(0xFF8FA3B8); // decorators / meta lines

const _kwStyle = TextStyle(color: _kwColor);
const _strStyle = TextStyle(color: _strColor);
const _numStyle = TextStyle(color: _numColor);
const _nameStyle = TextStyle(color: _nameColor, fontWeight: FontWeight.w700);
const _commentStyle = TextStyle(
  color: _commentColor,
  fontStyle: FontStyle.italic,
);
const _metaStyle = TextStyle(color: _metaColor);

// highlight.js class name → style. Prefix-matched (highlight emits compound
// names like "meta-string"), first hit wins, unknown classes inherit the
// base style so nothing ever disappears.
const Map<String, TextStyle> _classStyles = {
  'keyword': _kwStyle,
  'built_in': _kwStyle,
  'builtin-name': _kwStyle,
  'type': _kwStyle,
  'literal': _numStyle,
  'number': _numStyle,
  'symbol': _numStyle,
  'bullet': _numStyle,
  'string': _strStyle,
  'regexp': _strStyle,
  'template-variable': _strStyle,
  'subst': _strStyle,
  'comment': _commentStyle,
  'quote': _commentStyle,
  'doctag': _commentStyle,
  'title': _nameStyle,
  'section': _nameStyle,
  'name': _nameStyle,
  'selector-tag': _nameStyle,
  'selector-class': _nameStyle,
  'selector-id': _nameStyle,
  'function': _nameStyle,
  'class': _nameStyle,
  'meta': _metaStyle,
  'attr': _metaStyle,
  'attribute': _metaStyle,
  'params': TextStyle(),
  'strong': TextStyle(fontWeight: FontWeight.w700),
  'emphasis': TextStyle(fontStyle: FontStyle.italic),
};

TextStyle? _styleForClass(String? className) {
  if (className == null || className.isEmpty) return null;
  final direct = _classStyles[className];
  if (direct != null) return direct;
  for (final entry in _classStyles.entries) {
    if (className.startsWith(entry.key)) return entry.value;
  }
  return null;
}

/// highlight.js language id for a file path, or null when the file should be
/// rendered as plain text. `.gd` maps to python — the package ships no
/// GDScript grammar and Python is its closest relative (def/if/#/strings).
String? highlightLanguageForPath(String path) {
  final name = path.split('/').last.toLowerCase();
  if (name == 'dockerfile') return 'dockerfile';
  if (name == 'makefile') return 'makefile';
  final dot = name.lastIndexOf('.');
  if (dot < 0) return null;
  switch (name.substring(dot + 1)) {
    case 'py':
      return 'python';
    case 'dart':
      return 'dart';
    case 'js':
    case 'mjs':
    case 'cjs':
    case 'jsx':
      return 'javascript';
    case 'ts':
    case 'tsx':
      return 'typescript';
    case 'json':
      return 'json';
    case 'yaml':
    case 'yml':
      return 'yaml';
    case 'toml':
    case 'ini':
    case 'cfg':
    case 'conf':
      return 'ini';
    case 'sh':
    case 'bash':
    case 'zsh':
      return 'bash';
    case 'md':
    case 'markdown':
      return 'markdown';
    case 'html':
    case 'htm':
    case 'xml':
    case 'svg':
    case 'svelte':
    case 'vue':
    case 'tscn':
    case 'tres':
      return 'xml';
    case 'css':
      return 'css';
    case 'scss':
      return 'scss';
    case 'sql':
      return 'sql';
    case 'rs':
      return 'rust';
    case 'go':
      return 'go';
    case 'c':
    case 'h':
    case 'cc':
    case 'cpp':
    case 'hpp':
      return 'cpp';
    case 'cs':
      return 'cs';
    case 'java':
      return 'java';
    case 'kt':
      return 'kotlin';
    case 'swift':
      return 'swift';
    case 'rb':
      return 'ruby';
    case 'php':
      return 'php';
    case 'lua':
      return 'lua';
    case 'gd':
      return 'python';
    case 'godot':
    case 'import':
      return 'ini';
    case 'diff':
    case 'patch':
      return 'diff';
    default:
      return null;
  }
}

// Styles are merged down onto the LEAF text spans rather than left on
// wrapper spans: highlight's tree puts the class on a text-less parent
// ("keyword" wrapping a plain "def" leaf), and Flutter's span walker skips
// text-less spans entirely — a style stranded on a wrapper is invisible to
// visitChildren-based consumers even though it happens to paint.
List<InlineSpan> _spansFromNodes(List<Node> nodes, [TextStyle? inherited]) {
  final spans = <InlineSpan>[];
  for (final node in nodes) {
    final own = _styleForClass(node.className);
    final effective = inherited == null
        ? own
        : (own == null ? inherited : inherited.merge(own));
    final children = node.children;
    if (children != null && children.isNotEmpty) {
      spans.addAll(_spansFromNodes(children, effective));
    } else if (node.value != null && node.value!.isNotEmpty) {
      spans.add(TextSpan(text: node.value, style: effective));
    }
  }
  return spans;
}

/// Parses `source` as `language` and returns a styled span tree carrying
/// `baseStyle`. Falls back to one unstyled span (never throws, never drops
/// text) when the language is unknown or parsing fails.
TextSpan highlightedCodeSpan(
  String source,
  String? language, {
  TextStyle? baseStyle,
}) {
  if (language != null && language.isNotEmpty) {
    try {
      final result = highlight.parse(source, language: language);
      final nodes = result.nodes;
      if (nodes != null && nodes.isNotEmpty) {
        return TextSpan(style: baseStyle, children: _spansFromNodes(nodes));
      }
    } catch (_) {
      // Fall through to plain text below.
    }
  }
  return TextSpan(text: source, style: baseStyle);
}

/// Flattened plain text of a span tree — used by tests to prove highlighting
/// never loses or reorders a single character of the file.
String spanPlainText(InlineSpan span) {
  final buffer = StringBuffer();
  span.visitChildren((child) {
    if (child is TextSpan && child.text != null) buffer.write(child.text);
    return true;
  });
  return buffer.toString();
}
