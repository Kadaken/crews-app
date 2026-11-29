// Being told a client is out of date, and being able to fix it in one press.
//
// Reported: "Codex and Claude had updates recently and Crews never informed me
// anywhere. There is no easy path to updating a client within Crews and I don't
// have an alert of any kind. The options menu is a bit busy and I wouldn't
// even know where to look."
//
// And then, from the Connections tab: Codex shown as "Unavailable - missing
// executable" in red. It was not missing; the symlink was being replaced by an
// update at the second Crews looked.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();

  test('clients live with the agents, not under connections', () {
    // "Agents belong with agents. Connections are what the agents connect to."
    final agents = source.indexOf('Widget _agentsPanel()');
    final connections = source.indexOf('Widget _connectionsPanel()');
    final card = source.indexOf('_allUpdatesCard()');
    expect(agents, greaterThan(0));
    expect(card, greaterThan(agents));
    expect(card, lessThan(connections));
  });

  test('an outdated client is announced without being looked for', () {
    expect(source.contains('_checkClientsBehind'), isTrue);
    expect(source.contains('var _clientsBehind = <String>[];'), isTrue);
  });

  test('the badge names which client, not just that something is up', () {
    // Wording changed 2026-09-08 — it now also names the tab it opens and
    // goes there. The rule this guards is unchanged: never a bare dot.
    expect(source.contains("'Update available for '"), isTrue);
    expect(source.contains(r"${clientsBehind.join(', ')}"), isTrue);
  });

  test('the startup check is a held timer, cancelled on dispose', () {
    // A bare Future.delayed left a pending timer behind and would fire into a
    // disposed widget.
    expect(source.contains('_clientCheckTimer = Timer('), isTrue);
    expect(source.contains('_clientCheckTimer?.cancel();'), isTrue);
  });

  test('a failed client re-checks itself once, not forever', () {
    // A client caught mid-update reads as missing and clears itself; a
    // genuinely missing one must not re-check for ever.
    expect(source.contains('_recheckedFailedClients = true;'), isTrue);
    expect(source.contains('_recheckedFailedClients = false;'), isTrue);
  });

  test('one button updates every client that is behind', () {
    expect(source.contains('crews-update-all-clients'), isTrue);
    expect(source.contains('Future<void> _updateAllClients()'), isTrue);
  });

  test('the button is hidden when there is nothing to update', () {
    expect(source.contains('if (_clientsToUpdate.isNotEmpty) ...['), isTrue);
  });

  test('updates run one at a time', () {
    // Two package managers writing the same node_modules tree at once is how a
    // half-installed client happens -- which is what showed as missing.
    final start = source.indexOf('Future<void> _updateAllClients()');
    final block = source.substring(start, start + 900);
    expect(block.contains('for (final update in pending)'), isTrue);
    expect(block.contains('await _updateClientInstall(update)'), isTrue);
  });
}
