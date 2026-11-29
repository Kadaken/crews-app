// A project chat opens in its project, never in Conversations.
//
// Reported after reopening Crews: "right back to the conversations, not the
// project. and that's the project chat displayed there... conversations is
// strictly for conversations only."
//
// Two faults behind it. The Options dialog sent a hand-built display-
// preferences map, and the bridge stores that map whole -- so pressing Save
// there DELETED the saved sidebar tab. With it gone the fallback is
// 'primary', and the restored project chat came along.
import 'dart:io';

import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession chat({String projectRoot = '', String cwd = ''}) {
  return CrewsSession.fromJson({
    'id': 's1',
    'title': 'codeop 1',
    'agent': 'claude',
    'project_root': projectRoot,
    'cwd': cwd,
  });
}

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('the restored chat decides, not the stored preference', () {
    expect(
      bootSessionScope(
        storedScope: 'primary',
        restoredSession: chat(
          projectRoot: '/home/example-user/Projects/codeop',
        ),
        bootProjectRoot: '',
      ),
      'project',
    );
  });

  test('a loose chat still opens where it was left', () {
    expect(
      bootSessionScope(
        storedScope: 'primary',
        restoredSession: chat(),
        bootProjectRoot: '',
      ),
      'primary',
    );
    expect(
      bootSessionScope(
        storedScope: 'project',
        restoredSession: chat(),
        bootProjectRoot: '',
      ),
      'project',
    );
  });

  test('with nothing stored, the boot file still counts', () {
    expect(
      bootSessionScope(
        storedScope: '',
        restoredSession: null,
        bootProjectRoot: '/home/example-user/Projects/codeop',
      ),
      'project',
    );
    expect(
      bootSessionScope(
        storedScope: '',
        restoredSession: null,
        bootProjectRoot: '',
      ),
      'primary',
    );
  });

  test('Options saves on top of what is there, never over it', () {
    // The six settings that dialog owns must not take the rest with them.
    final start = main.indexOf(
      'displayPreferences: {\n          ...widget.displayPreferences,',
    );
    expect(start, greaterThan(0));
    final block = main.substring(start, start + 500);
    for (final owned in const [
      'app_scale',
      'chat_text_scale',
      'reading_font',
      'favorite_agent_keys',
      'turn_cost_limit_usd',
      'turn_minutes_limit',
    ]) {
      expect(block.contains(owned), isTrue, reason: owned);
    }
  });

  test('the boot file and the preference are written together', () {
    final start = main.indexOf(
      'Future<void> _persistSessionScope(String scope) async {',
    );
    expect(start, greaterThan(0));
    expect(
      main.substring(start, start + 700).contains('_rememberBootView();'),
      isTrue,
    );
  });
}
