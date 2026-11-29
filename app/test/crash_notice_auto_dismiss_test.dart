// A machine-crash banner sat over the Viewer indefinitely until clicked --
// across an application restart, because the poll that restores the crash
// list has no idea the notice was ever seen. MachineCrashNotice fixes that
// by acknowledging itself through the same dismissal path a manual close
// uses, once its own timer expires.
//
// The widget itself never removes its own text; it delegates that to its
// parent's dismissal callback, exactly like _dismissMachineCrash in the real
// app drops the crash from its list. So the harness here is stateful and
// actually removes the notice on callback, the same way the real app does --
// a harness that only records callback calls could pass while the widget
// never disappears from the screen.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const crash = MachineCrash(id: 'crash-1', text: 'obs crashed reading memory');
  const shortDuration = Duration(milliseconds: 200);

  testWidgets(
    'before its deadline the notice stays and nothing fires; at the deadline it disappears and fires once',
    (tester) async {
      final dismissed = <String>[];
      await tester.pumpWidget(
        _Harness(
          crash: crash,
          autoDismissAfter: shortDuration,
          onDismiss: (crash) => dismissed.add(crash.id),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(dismissed, isEmpty, reason: 'must not fire before its deadline');
      expect(find.text('obs crashed reading memory'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 150));
      expect(dismissed, ['crash-1']);
      expect(find.text('obs crashed reading memory'), findsNothing);
    },
  );

  testWidgets(
    'manual dismissal removes it immediately and the expired timer cannot invoke dismissal again',
    (tester) async {
      final dismissed = <String>[];
      await tester.pumpWidget(
        _Harness(
          crash: crash,
          autoDismissAfter: shortDuration,
          onDismiss: (crash) => dismissed.add(crash.id),
        ),
      );

      await tester.tap(find.byTooltip('Dismiss this crash notice'));
      await tester.pump();
      expect(dismissed, ['crash-1']);
      expect(find.text('obs crashed reading memory'), findsNothing);

      // Let the original 200ms timer's deadline pass. If it were still armed
      // it would call onDismissCrash a second time.
      await tester.pump(const Duration(milliseconds: 250));
      expect(dismissed, ['crash-1']);
    },
  );
}

/// Mirrors the real app's ownership boundary: the notice widget only calls
/// back on dismissal, and it is this parent -- like _ProjectWorkspaceView's
/// owner and _dismissMachineCrash -- that actually removes it from the tree.
class _Harness extends StatefulWidget {
  const _Harness({
    required this.crash,
    required this.autoDismissAfter,
    required this.onDismiss,
  });

  final MachineCrash crash;
  final Duration autoDismissAfter;
  final void Function(MachineCrash crash) onDismiss;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  MachineCrash? _crash;

  @override
  void initState() {
    super.initState();
    _crash = widget.crash;
  }

  void _dismiss(MachineCrash crash) {
    widget.onDismiss(crash);
    setState(() => _crash = null);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: _crash == null
            ? const SizedBox.shrink()
            : MachineCrashNotice(
                crash: _crash!,
                onDismissCrash: _dismiss,
                autoDismissAfter: widget.autoDismissAfter,
              ),
      ),
    );
  }
}
