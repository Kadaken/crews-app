// BUILD 57 START 104: a keyed Relay queue entry carries a real backend
// admission under its exact key -- editing or merging its text would send
// something the target never actually admitted under that key. This drives
// the real, now-public production `QueueDialog` widget directly (never a
// source-shape/string assertion against main.dart) with a mix of one keyed
// Relay entry and ordinary owner entries, proving in one scenario: the
// keyed entry cannot be edited or merged, its other real controls (move,
// hold, Send now, Delete) stay available, "Copy as new message" produces a
// separate ordinary editable copy while leaving the original untouched, and
// ordinary entries keep the existing Merge All behavior once the keyed
// entry is gone.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

QueuedPrompt _keyedPrompt() => QueuedPrompt(
  prompt: 'Keyed hand-off content',
  attachments: const ['/workspace/relay-drain-test/keyed-attachment.png'],
  model: 'm1',
  effort: 'e1',
  handoffAdmissionKey: 'admission-key-1',
  relayForwardSourceSessionId: 'builder-1',
  relayForwardKey: 'forward-key-1',
);

QueuedPrompt _ownerPrompt(String text) =>
    QueuedPrompt(prompt: text, model: 'm1', effort: 'e1');

void main() {
  testWidgets(
    'a keyed Relay entry is immutable and unmergeable; Copy as new message '
    'produces a separate ordinary copy and leaves the original untouched; '
    'ordinary entries keep Merge All once the keyed entry is gone',
    (tester) async {
      // START 105: the dialog's own header row is now a responsive,
      // wrapping layout that must fit real content at normal 1.0 text
      // scale -- no scale workaround, no outer-viewport trick. This is
      // Crews's own documented minimum window size, not a size picked to
      // dodge an overflow (the dialog's content is capped at 1120 logical
      // pixels by its own ConstrainedBox regardless of a wider outer view).
      tester.view.physicalSize = const Size(1500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final keyed = _keyedPrompt();
      final ownerA = _ownerPrompt('Owner message A');
      var items = [keyed, ownerA];
      List<QueuedPrompt>? lastCommit;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: QueueDialog(
                initial: items,
                onCommit: (next) {
                  lastCommit = next;
                  items = next;
                },
                onFireNow: () {},
                isSessionBusy: () => false,
                held: false,
                onHeldChanged: (_) {},
                models: const ['m1', 'm2'],
                efforts: const ['e1', 'e2'],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Proves the header is a genuinely responsive layout at normal
      // 1.0 scale -- no RenderFlex overflow, no thrown exception at all.
      expect(tester.takeException(), isNull);

      // 1. Selecting the keyed entry (the default selection, index 0)
      // renders the exact immutability banner.
      expect(find.byKey(const ValueKey('queue-keyed-banner')), findsOneWidget);
      expect(find.text('Relay hand-off, cannot be edited.'), findsOneWidget);

      // 2. Prompt cannot be changed: the real production TextField is
      // read-only for the keyed selection.
      final editorField = tester.widget<TextField>(find.byType(TextField));
      expect(editorField.readOnly, isTrue);

      // Model/effort cannot be changed: exactly the keyed row's two pill
      // dropdowns (model, effort) are disabled -- every ordinary row's
      // (ownerA's) two stay enabled.
      final dropdowns = tester
          .widgetList<DropdownButton<String>>(
            find.byType(DropdownButton<String>),
          )
          .toList();
      expect(dropdowns, hasLength(4)); // 2 items x (model + effort)
      final disabledCount = dropdowns.where((d) => d.onChanged == null).length;
      expect(
        disabledCount,
        2,
        reason: 'only the keyed row\'s model and effort pills are disabled',
      );

      // Save and Revert cannot mutate a keyed selection -- both real
      // buttons are disabled (no dirty state is even reachable through
      // the read-only field).
      final saveButton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('queue-save')),
      );
      expect(saveButton.onPressed, isNull);
      final revertButton = tester.widget<TextButton>(
        find.byKey(const ValueKey('queue-revert')),
      );
      expect(revertButton.onPressed, isNull);

      // 3. Merge All is unavailable while the keyed entry is in the set
      // (two items, one of them keyed).
      final mergeButtonBefore = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('queue-merge-all')),
      );
      expect(mergeButtonBefore.onPressed, isNull);

      // 4. Move, hold, Send now and Delete remain available for the keyed
      // entry -- the real controls are not disabled by this correction.
      // (Not executed: the brief only requires the controls stay live.)
      // ListView.builder renders each card's up-arrow then down-arrow in
      // item order -- the keyed entry is item 0, so its down arrow is the
      // second QueueReorderArrow (index 1): up is null only because it is
      // also the first item (an ordinary boundary, not this correction),
      // and down stays enabled since it is not the last item.
      final arrows = tester
          .widgetList<QueueReorderArrow>(find.byType(QueueReorderArrow))
          .toList();
      expect(arrows, hasLength(4)); // 2 items x (up + down)
      final keyedDownArrow = arrows[1];
      expect(keyedDownArrow.tooltip, 'Move queued message down');
      expect(keyedDownArrow.onTap, isNotNull);
      final holdToggle = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('queue-hold-toggle')),
      );
      expect(holdToggle.onPressed, isNotNull);
      final sendNow = tester.widget<FilledButton>(
        find.byKey(const ValueKey('queue-send-now')),
      );
      expect(sendNow.onPressed, isNotNull);
      final deleteButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('queue-delete')),
      );
      expect(deleteButton.onPressed, isNotNull);

      // 5. Copy as new message: commits a second QueuedPrompt with the
      // same prompt/attachments/model/effort but no Relay identity.
      await tester.tap(find.byKey(const ValueKey('queue-copy-as-new')));
      await tester.pumpAndSettle();
      // The queue count changed (2 -> 3 items, subtitle text grows) --
      // the responsive header still fits with no overflow.
      expect(tester.takeException(), isNull);

      expect(lastCommit, isNotNull);
      expect(items, hasLength(3));
      final copy = items.last;
      expect(copy.prompt, keyed.prompt);
      expect(copy.attachments, keyed.attachments);
      expect(copy.model, keyed.model);
      expect(copy.effort, keyed.effort);
      expect(copy.handoffAdmissionKey, isEmpty);
      expect(copy.relayForwardSourceSessionId, isEmpty);
      expect(copy.relayForwardKey, isEmpty);
      expect(copy.isKeyed, isFalse);

      // 6. The original keyed object is still present with its exact
      // original content and all three identity fields unchanged.
      final originalStill = items.firstWhere(
        (p) => p.handoffAdmissionKey == 'admission-key-1',
      );
      expect(originalStill.prompt, keyed.prompt);
      expect(originalStill.attachments, keyed.attachments);
      expect(originalStill.model, keyed.model);
      expect(originalStill.effort, keyed.effort);
      expect(
        originalStill.relayForwardSourceSessionId,
        keyed.relayForwardSourceSessionId,
      );
      expect(originalStill.relayForwardKey, keyed.relayForwardKey);

      // 7. The new copy is selected and editable as an ordinary owner
      // message -- the same real TextField is now read-write, and typing
      // into it makes Save reachable.
      final editorAfterCopy = tester.widget<TextField>(find.byType(TextField));
      expect(editorAfterCopy.readOnly, isFalse);
      await tester.enterText(find.byType(TextField), 'Edited copy content');
      await tester.pump();
      final saveAfterEdit = tester.widget<FilledButton>(
        find.byKey(const ValueKey('queue-save')),
      );
      expect(saveAfterEdit.onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('queue-save')));
      await tester.pumpAndSettle();
      expect(items.last.prompt, 'Edited copy content');
      expect(items.last.isKeyed, isFalse);

      // 8. Delete the keyed original explicitly. The two remaining
      // entries (ownerA and the now-edited copy) are both ordinary and
      // can still use the existing Merge All behavior.
      // The card title is "<position>. <title>" (e.g. "1. Keyed hand-off
      // content"), not the bare prompt text.
      await tester.tap(find.textContaining('Keyed hand-off content'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('queue-delete')));
      await tester.pumpAndSettle();

      expect(items, hasLength(2));
      expect(items.any((p) => p.isKeyed), isFalse);

      final mergeButtonAfter = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('queue-merge-all')),
      );
      expect(mergeButtonAfter.onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('queue-merge-all')));
      await tester.pumpAndSettle();
      expect(items, hasLength(1));
      expect(items.single.prompt, contains('Owner message A'));
      expect(items.single.prompt, contains('Edited copy content'));
    },
  );
}
