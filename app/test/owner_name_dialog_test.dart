import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:crews_app/command_palette.dart';
import 'package:crews_app/crew_owner_wait.dart';

void main() {

  testWidgets('Set your name: Save returns the typed name, Cancel returns null',
      (tester) async {
    Future<String?>? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showOwnerNameDialog(
            context,
            title: 'Set your name',
            initialName: 'Owner',
          ),
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Owner'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Robin');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(await result, 'Robin');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  test('the saved name is what the crew wait reads back', () {
    expect(crewOwnerNameFromPreferences({kCrewOwnerNameKey: 'Robin'}), 'Robin');
    expect(crewOwnerNameFromPreferences({}), kCrewOwnerDefaultName);
    expect(blockingOwnerQuestion('Robin: which port?', ownerName: 'Robin'), 'which port?');
  });
}
