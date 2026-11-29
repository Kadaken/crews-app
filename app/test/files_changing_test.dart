// The one progress signal that does not depend on the agent being right.
//
// An agent said "8 more minutes" about a build that had already died. A file
// with a new timestamp cannot lie in that way.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 2, 20, 0, 0);

  test('it names the file being written', () {
    final one = FilesChanging(
      paths: const ['build/linux/x64/release/bundle/crews'],
      count: 1,
      at: now,
    );
    expect(filesChangingLabel(one), 'writing crews');
  });

  test('many files become a name and a count, not a list', () {
    final many = FilesChanging(
      paths: const ['a.o', 'b.o', 'c.o'],
      count: 412,
      at: now,
    );
    // A build touching 412 files must not print 412 lines into the chat.
    expect(filesChangingLabel(many), 'writing a.o +411 more');
  });

  test('it goes stale so a finished build stops claiming to write', () {
    final changing = FilesChanging(paths: const ['a.o'], count: 1, at: now);
    expect(changing.freshAt(now.add(const Duration(seconds: 5))), isTrue);
    expect(changing.freshAt(now.add(const Duration(seconds: 30))), isFalse);
  });
}
