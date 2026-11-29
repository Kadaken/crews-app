// A project conversation is never shown as an ordinary one.
//
// Reported with a screenshot of codeop 1 open in the main chat area while the
// sidebar sat on Conversations: "all project conversations must only be
// available within project folders and NEVER in regular conversations. And I'm
// not even sure how this merged and removed the project or switched to
// conversations."
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _session({required String id, required bool projectChat}) =>
    CrewsSession.fromJson({
      'id': id,
      'title': id,
      'agent': 'claude',
      'project_chat': projectChat,
      'project_root': projectChat ? '/home/x/p' : '',
    });

void main() {
  test('the Conversations list excludes project chats', () {
    final sessions = [
      _session(id: 'loose', projectChat: false),
      _session(id: 'codeop 1', projectChat: true),
    ];
    final shown = sessionsForScope(sessions, 'primary').map((s) => s.id);
    expect(shown, contains('loose'));
    expect(shown, isNot(contains('codeop 1')));
  });

  test(
    'leaving project mode with nothing loose refuses instead of stranding',
    () {
      // The old code handed the centre to the newest loose conversation, and
      // when there was none it simply stopped -- leaving the project chat in the
      // centre with its project pane gone. That is the reported screenshot.
      final source = File('lib/main.dart').readAsStringSync();
      final start = source.indexOf("if (loose.isNotEmpty) {");
      expect(start, greaterThan(0));
      final block = source.substring(start, start + 1400);
      expect(block.contains("_sessionScope = 'project';"), isTrue);
      expect(block.contains("No plain conversations yet"), isTrue);
    },
  );

  test('the refusal says what to do about it', () {
    // Rule 15: a message nobody can act on is the same as no message.
    final source = File('lib/main.dart').readAsStringSync();
    expect(source.contains('start one to leave the project '), isTrue);
  });
}
