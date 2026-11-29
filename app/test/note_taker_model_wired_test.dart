// The "Ollama model" box is wired to what it types, not thrown away.
//
// Found dead in the 2026-09-08 options audit: the value was saved and never
// read by anything, so a typed model name did nothing. The backend side is
// fixed in crews_server.py; this locks the Flutter side does not silently
// disagree with the backend's real default (qwen2.5-coder:7b, not qwen3:8b,
// which belongs to a different unreached code path).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('the display default matches the model that actually runs', () {
    expect(main.contains("'qwen2.5-coder:7b'"), isTrue);
    // The old, wrong default is gone from both the load and save sides.
    final loadStart = main.indexOf('_memoryModel.text =');
    final saveStart = main.indexOf("'ollama_model': _memoryModel.text.trim()");
    expect(loadStart, greaterThan(0));
    expect(saveStart, greaterThan(0));
    expect(
      main.substring(loadStart, loadStart + 120).contains('qwen3:8b'),
      isFalse,
    );
    expect(
      main.substring(saveStart, saveStart + 120).contains('qwen3:8b'),
      isFalse,
    );
  });

  test('the box explains it now actually does something', () {
    expect(main.contains('a bigger local model'), isTrue);
  });
}
