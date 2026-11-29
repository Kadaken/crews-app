// 2026-09-10 audit fix #4: the Terminal pane's "Live shell"/"Stopped" dot is
// driven entirely by `_alive`. The poll's catch block used to only set
// `_error`, never touching `_alive` -- a run of poll failures (a dropped
// bridge connection, a torn-down workspace) left the dot frozen on whatever
// it last was, usually green, for a shell that may have already died.
//
// Source-shape: `_pollOutput` needs a live bridge connection to exercise for
// real, same reasoning as the other network-dependent panes in this file
// (widget_test.dart's own precedent for _Conversation/_TerminalView-shaped
// widgets).
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  group('the Terminal pane\'s Live shell dot never lies (source-shape)', () {
    test('a run of consecutive poll failures is tracked, not just the '
        'latest error message', () {
      final start = source.indexOf('class _TerminalViewState');
      final body = source.substring(start, start + 1200);
      expect(body.contains('int _consecutivePollErrors = 0;'), isTrue);
    });

    test('three consecutive failures stop the dot claiming the shell is '
        'alive', () {
      final start = source.indexOf('Future<void> _pollOutput()');
      final body = source.substring(start, start + 1200);
      final catchStart = body.indexOf('} catch (error) {');
      expect(catchStart, greaterThan(-1));
      final catchBody = body.substring(catchStart);
      expect(catchBody.contains('_consecutivePollErrors++'), isTrue);
      expect(
        catchBody.contains('if (_consecutivePollErrors >= 3) _alive = false;'),
        isTrue,
        reason:
            'a few isolated errors are just noise -- several in a row means it no longer knows the shell is alive',
      );
    });

    test('a successful poll resets the failure count, so one bad tick '
        'does not linger', () {
      final start = source.indexOf('Future<void> _pollOutput()');
      final body = source.substring(start, start + 800);
      final trySectionEnd = body.indexOf('} catch (error) {');
      expect(trySectionEnd, greaterThan(-1));
      final trySection = body.substring(0, trySectionEnd);
      expect(trySection.contains('_consecutivePollErrors = 0;'), isTrue);
    });

    test('the counter resets when the session changes, so a fresh '
        'shell starts with a clean slate', () {
      final start = source.indexOf(
        'void didUpdateWidget(covariant _TerminalView oldWidget)',
      );
      final body = source.substring(start, start + 500);
      expect(body.contains('_consecutivePollErrors = 0;'), isTrue);
    });
  });
}
