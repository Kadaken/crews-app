// BUILD 60: the stop-reason bar and safe Continue. Wording/resumability
// table plus the widget itself; the dispatch/queue/idempotency cases run
// against the real mounted app in crew_autopilot_controls_test.dart.
import 'package:crews_app/crew_workspace.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final table =
      <
        String,
        ({
          RelayAutopilotStopReason? reason,
          String? detail,
          String status,
          bool show,
          bool resumable,
        })
      >{
        'paused': (
          reason: RelayAutopilotStopReason.paused,
          detail: null,
          status: 'Paused',
          show: true,
          resumable: true,
        ),
        'owner input': (
          reason: RelayAutopilotStopReason.ownerInput,
          detail: null,
          status: 'Waiting on you',
          show: true,
          resumable: false,
        ),
        'coordinator': (
          reason: RelayAutopilotStopReason.coordinatorInput,
          detail: null,
          status: 'Paused',
          show: true,
          resumable: false,
        ),
        'unanswered question': (
          reason: RelayAutopilotStopReason.unansweredQuestion,
          detail: null,
          status: 'Waiting on you',
          show: true,
          resumable: false,
        ),
        'complete': (
          reason: RelayAutopilotStopReason.complete,
          detail: null,
          status: 'All done',
          show: false,
          resumable: false,
        ),
        'malformed': (
          reason: RelayAutopilotStopReason.malformedHandoff,
          detail: null,
          status: 'Stopped: the last reply was not a valid handoff',
          show: true,
          resumable: false,
        ),
        'repeated round': (
          reason: RelayAutopilotStopReason.repeatedRound,
          detail: null,
          status: 'Stopped: waiting for a new round',
          show: true,
          resumable: false,
        ),
        'source turn error': (
          reason: RelayAutopilotStopReason.turnError,
          detail: null,
          status: 'Stopped: a turn ended in an error',
          show: true,
          resumable: false,
        ),
        'usage limit': (
          reason: RelayAutopilotStopReason.limitReached,
          detail: null,
          status: 'Stopped: a usage limit was reached',
          show: true,
          resumable: true,
        ),
        'delivery failed': (
          reason: RelayAutopilotStopReason.turnError,
          detail: kCrewDetailDeliveryFailed,
          status: 'Stopped: the delivery could not be confirmed',
          show: true,
          resumable: true,
        ),
        'target busy': (
          reason: RelayAutopilotStopReason.turnError,
          detail: kCrewDetailTargetBusy,
          status: 'Stopped: the target session is busy',
          show: true,
          resumable: true,
        ),
      };

  group('one wording source for rail and bar', () {
    table.forEach((name, row) {
      test(name, () {
        final info = crewStopInfo(reason: row.reason, detail: row.detail);
        expect(info.status, row.status);
        expect(info.showContinue, row.show);
        expect(info.resumable, row.resumable);
        expect(
          info.explain,
          isNot(info.status),
          reason: 'the bar sentence must not repeat the rail status text',
        );
        expect(info.explain.trim(), isNotEmpty);
      });
    });
  });

  Widget mount({
    required String? bar,
    bool show = true,
    bool can = true,
    VoidCallback? onContinue,
    double scale = 1.0,
    bool running = false,
  }) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(1500, 800),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          body: CrewWorkspace(
            projectLabel: 'p',
            statusText: '2 chats connected',
            architectBuilderPanes: const SizedBox.expand(),
            filesPane: const SizedBox.shrink(),
            workDonePane: const SizedBox.shrink(),
            autoSelected: true,
            running: running,
            crewStatusText: 'Paused',
            onToggleAuto: (_) {},
            onStart: () {},
            onPause: () {},
            onAllDone: () {},
            onClose: () {},
            stopBarText: bar,
            showContinue: show,
            canContinue: can,
            onContinue: onContinue,
          ),
        ),
      ),
    );
  }

  testWidgets('no bar when there is nothing to explain', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(mount(bar: null));
    expect(find.byKey(const ValueKey('crew-stop-bar')), findsNothing);
  });

  testWidgets('enabled Continue fires once per press', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var n = 0;
    await tester.pumpWidget(
      mount(bar: 'Paused. Press Continue.', onContinue: () => n++),
    );
    expect(find.text('Paused. Press Continue.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('crew-continue')));
    expect(n, 1);
  });

  testWidgets('disabled Continue does nothing; complete hides it', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1500, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var n = 0;
    await tester.pumpWidget(mount(bar: 'x', can: false, onContinue: () => n++));
    await tester.tap(
      find.byKey(const ValueKey('crew-continue')),
      warnIfMissed: false,
    );
    expect(n, 0);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const ValueKey('crew-continue')))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(mount(bar: 'x', show: false));
    expect(find.byKey(const ValueKey('crew-continue')), findsNothing);
    expect(find.byKey(const ValueKey('crew-stop-bar')), findsOneWidget);
  });

  for (final scale in [1.0, 1.4]) {
    for (final row in table.entries) {
      testWidgets('${row.key} fits at 1500x800, scale $scale', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1500, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final info = crewStopInfo(
          reason: row.value.reason,
          detail: row.value.detail,
        );
        await tester.pumpWidget(
          mount(
            bar: info.explain,
            show: info.showContinue,
            can: info.resumable,
            scale: scale,
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text(info.explain), findsOneWidget);
        expect(find.byKey(const ValueKey('crew-mode-manual')), findsOneWidget);
        expect(find.byKey(const ValueKey('crew-start')), findsOneWidget);
        expect(find.byKey(const ValueKey('crew-close')), findsOneWidget);
      });
    }
  }
}
