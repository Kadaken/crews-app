// A badge must name its destination and land on it.
//
// Reported 2026-09-08: "there is an orange dot on the settings menu. I don't
// know why or where it goes in the setting smenu. Please for any dots, have
// them routable by showing where the dot goes in the menu."
//
// The dot means a CLI client (Claude Code, Codex, …) has a newer version. That
// lives in Options > Agents, at the top of the panel. The dot used to open
// Options on whatever tab it opens by default, leaving him to hunt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final main = File('lib/main.dart').readAsStringSync();

  test('the tooltip says what the dot is AND where it goes', () {
    expect(main.contains("'Update available for '"), isTrue);
    expect(main.contains("opens Options > "), isTrue);
    expect(main.contains("Agents, where the dot is"), isTrue);
  });

  test('pressing it lands on that tab, not the default one', () {
    expect(
      main.contains("clientsBehind.isEmpty ? 'replies' : 'agents'"),
      isTrue,
    );
    expect(main.contains('final void Function(String tab) onOptions;'), isTrue);
    expect(
      main.contains('onOptions: (tab) => _showOptionsDialog(initialTab: tab),'),
      isTrue,
    );
  });

  test('the tab it names exists', () {
    expect(main.contains("_OptionsTabSpec('agents', 'Agents'"), isTrue);
    expect(main.contains("'agents' => _agentsPanel(),"), isTrue);
  });

  test('and that panel is where the updates actually are', () {
    // Landing on a tab that does not explain the dot would be the same
    // failure in a different place.
    final start = main.indexOf('Widget _agentsPanel() {');
    expect(start, greaterThan(0));
    expect(
      main.substring(start, start + 400).contains('_allUpdatesCard()'),
      isTrue,
    );
  });

  test('no dot means no detour — Options opens where it always did', () {
    expect(main.contains("String initialTab = 'replies'"), isTrue);
  });
}
