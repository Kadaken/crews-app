// BUILD 40: a reply whose file-work claim executed tools did not confirm
// must render as "Unverified" -- both live (the /send stream's terminal
// status assigned directly to a freshly constructed CrewsMessage) and after
// reload (CrewsMessage.fromJson from a persisted turn) -- never silently
// falling through to "Done", which is exactly what an unconditional
// completed-status render would have done before this build.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a live message constructed with status "unverified" renders '
      'statusLabel "Unverified", never "Done"', () {
    final message = CrewsMessage(
      id: 'turn-1',
      role: 'assistant',
      content: 'Created value-proof.txt.\n\nFiles changed: 0.',
      status: 'unverified',
      model: 'qwen3-coder:30b',
    );

    expect(message.statusLabel, 'Unverified');
    expect(message.statusLabel, isNot('Done'));
  });

  test('a message reconstructed from a persisted turn (CrewsMessage.fromJson) '
      'with status "unverified" also renders "Unverified", never "Done"', () {
    final message = CrewsMessage.fromJson({
      'id': 'turn-1',
      'role': 'assistant',
      'content': 'Created value-proof.txt.\n\nFiles changed: 0.',
      'status': 'unverified',
      'model': 'qwen3-coder:30b',
    });

    expect(message.statusLabel, 'Unverified');
    expect(message.statusLabel, isNot('Done'));
  });

  test(
    'unverified is distinct from completed, error, and cancelled labels',
    () {
      String labelFor(String status) => CrewsMessage(
        id: 'turn-1',
        role: 'assistant',
        content: '',
        status: status,
        model: 'qwen3-coder:30b',
      ).statusLabel;

      expect(labelFor('unverified'), 'Unverified');
      expect(labelFor('completed'), 'Done');
      expect(labelFor('error'), 'Error');
      expect(labelFor('cancelled'), 'Cancelled');
    },
  );
}
