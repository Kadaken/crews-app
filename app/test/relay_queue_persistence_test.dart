// BUILD 57: QueuedPrompt is the durable, disk-persisted record a busy
// keyed Relay delivery lands in (main.dart's _sendPromptToSession busy
// branch) and the exact thing _persistSessionQueue()/its restore path
// read and write to config.json across a real restart -- so a "restart
// while pending" retry drains with the SAME admission key and the same
// source-forward identity, never a fresh key or a lost identity. These
// tests prove the wire shape directly: a relay-originated item's
// identity round-trips exactly, and an ordinary owner item's saved
// shape is byte-for-byte what it always was (item 6, no regression).
//
// The backend's own admission durability across a restart (the SAME
// keyed retry landing on the real, already-persisted turn, never a
// duplicate) is exhaustively covered against the real disk-backed
// session store in tests/test_relay_handoff_admission.py
// (test_response_lost_after_save_retry_returns_same_turn_no_duplicate
// and neighbors) -- unchanged by this build. This file is the missing
// other half: the Dart-side durable queue entry that must resume the
// SAME identity after a restart, which existing tests never covered
// because the fields did not exist before this build.
import 'dart:convert';

import 'package:crews_app/main.dart' show QueuedPrompt;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a relay-originated queue item (busy target) round-trips its exact '
      'admission key and source-forward identity through the real '
      'persisted wire shape', () {
    final original = QueuedPrompt(
      prompt: 'See RELAY_LOG/1-builder.md for full detail.',
      attachments: const [],
      model: 'Default',
      effort: 'Default',
      handoffAdmissionKey:
          '11:architect-1'
          '13:builder-1:msg-1'
          '8:complete'
          '1:1',
      relayForwardSourceSessionId: 'builder-1',
      relayForwardKey: 'builder-1:msg-1',
    );

    // The real round trip: encode to the exact JSON shape
    // _persistSessionQueue() writes, decode it back exactly as a fresh
    // process reading config.json after a restart would.
    final wire = jsonDecode(jsonEncode(original.toJson()));
    final restored = QueuedPrompt.fromJson(wire as Map<String, dynamic>);

    expect(restored.prompt, original.prompt);
    expect(restored.handoffAdmissionKey, original.handoffAdmissionKey);
    expect(
      restored.relayForwardSourceSessionId,
      original.relayForwardSourceSessionId,
    );
    expect(restored.relayForwardKey, original.relayForwardKey);
  });

  test('6. regression: an ordinary queued owner prompt keeps the exact same '
      'saved wire shape -- no Relay metadata leaks in', () {
    final ordinary = QueuedPrompt(
      prompt: 'write the report',
      attachments: const ['a.png'],
      model: 'Default',
      effort: 'High',
    );

    final json = ordinary.toJson();

    expect(json.keys, {'prompt', 'attachments', 'model', 'effort'});
    expect(json.containsKey('handoff_admission_key'), isFalse);
    expect(json.containsKey('relay_forward_source_session_id'), isFalse);
    expect(json.containsKey('relay_forward_key'), isFalse);

    final restored = QueuedPrompt.fromJson(
      jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
    );
    expect(restored.prompt, ordinary.prompt);
    expect(restored.attachments, ordinary.attachments);
    expect(restored.model, ordinary.model);
    expect(restored.effort, ordinary.effort);
    // No Relay identity on an ordinary item, before or after the round
    // trip.
    expect(restored.handoffAdmissionKey, isEmpty);
    expect(restored.relayForwardSourceSessionId, isEmpty);
    expect(restored.relayForwardKey, isEmpty);
  });

  test('an old, already-persisted ordinary queue item (no Relay keys at '
      'all in its saved JSON) restores with empty Relay identity', () {
    // Exactly the wire shape every ordinary queue item persisted
    // BEFORE this build has on disk right now -- proving a real
    // restart against pre-existing data still works.
    final legacyJson = {
      'prompt': 'old queued message',
      'attachments': <String>[],
      'model': '',
      'effort': '',
    };

    final restored = QueuedPrompt.fromJson(legacyJson);
    expect(restored.prompt, 'old queued message');
    expect(restored.handoffAdmissionKey, isEmpty);
    expect(restored.relayForwardSourceSessionId, isEmpty);
    expect(restored.relayForwardKey, isEmpty);
  });
}
