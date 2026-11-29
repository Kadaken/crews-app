// "When switching chat to left have it move project tree to the right.
// basically swap them." Before this fix, moving chat to the left only
// squeezed it in front of the tree -- the tree stayed adjacent to the
// viewer in the same fixed order every time, so it never actually reached
// the other side.
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('projectPaneOrder', () {
    test('chat on the right (default): tree, viewer, then chat', () {
      expect(
        projectPaneOrder('right', 'chat', 'seam', ['tree', 'seam2', 'viewer']),
        ['tree', 'seam2', 'viewer', 'seam', 'chat'],
      );
    });

    test('chat on the left: the tree ends up on the true opposite end, '
        'not sandwiched next to chat', () {
      final result = projectPaneOrder('left', 'chat', 'seam', [
        'tree',
        'seam2',
        'viewer',
      ]);
      expect(result, ['chat', 'seam', 'viewer', 'seam2', 'tree']);
      expect(result.first, 'chat');
      expect(result.last, 'tree', reason: 'the tree must reach the far end');
    });

    test('the viewer stays in the middle on both sides', () {
      const body = ['tree', 'seam2', 'viewer'];
      final onRight = projectPaneOrder('right', 'chat', 'seam', body);
      final onLeft = projectPaneOrder('left', 'chat', 'seam', body);
      expect(onRight[onRight.length ~/ 2], 'viewer');
      expect(onLeft[onLeft.length ~/ 2], 'viewer');
    });
  });
}
