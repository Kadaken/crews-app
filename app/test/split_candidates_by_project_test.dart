// "Why would I pair a project chat with a conversation chat? the goal is
// one agent as architect, the other as builder, for a project."
//
// The old rule gated Split on which SIDEBAR TAB a chat sat in
// (Conversations vs Projects) -- where you're currently looking, not which
// project a chat is actually working on. A chat can have its folder set to
// codeop while sitting in Conversations, not Projects; that chat and
// codeop's own project chat both work on codeop and should be pairable.
// splitCandidatesFor answers the real question: same project folder,
// whichever tab row either one happens to be shown in.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

class _Tab {
  const _Tab(this.id, this.projectRootOrCwd);
  final String id;
  final String projectRootOrCwd;
}

void main() {
  String idOf(_Tab t) => t.id;
  String rootOf(_Tab t) => t.projectRootOrCwd;

  test('two chats on the same project pair, whichever tab row either sits '
      'in -- the reported case exactly', () {
    final tabs = [
      const _Tab(
        'codeop-1',
        '/home/example-user/Projects/Open Projects/codeop',
      ),
      const _Tab(
        'codeop-4',
        '/home/example-user/Projects/Open Projects/codeop',
      ),
      const _Tab(
        'unrelated',
        '/home/example-user/Projects/Open Projects/other',
      ),
    ];
    final candidates = splitCandidatesFor('codeop-1', tabs, idOf, rootOf);
    expect(candidates.map(idOf), ['codeop-4']);
  });

  test('a chat on a different project is never offered', () {
    final tabs = [
      const _Tab('codeop-1', '/proj/codeop'),
      const _Tab('genesis-1', '/proj/genesis'),
    ];
    expect(splitCandidatesFor('codeop-1', tabs, idOf, rootOf), isEmpty);
  });

  test('a plain conversation with no project keeps every other tab, same '
      'as before this fix', () {
    final tabs = [
      const _Tab('loose', ''),
      const _Tab('codeop-1', '/proj/codeop'),
      const _Tab('genesis-1', '/proj/genesis'),
    ];
    final candidates = splitCandidatesFor('loose', tabs, idOf, rootOf);
    expect(candidates.map(idOf).toSet(), {'codeop-1', 'genesis-1'});
  });

  test('the source itself is never offered as its own candidate', () {
    final tabs = [const _Tab('only-one', '/proj/codeop')];
    expect(splitCandidatesFor('only-one', tabs, idOf, rootOf), isEmpty);
  });
}
