import 'package:crews_app/command_palette.dart';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _session({required String agent}) {
  return CrewsSession(
    id: 'session-1',
    title: 'Test session',
    rawAgent: agent,
    agent: agent,
    model: 'Auto',
    effort: 'Default',
    cwd: '',
    projectRoot: '',
    origin: '',
    updatedAtIso: '',
    contextPercent: 0,
    compactCount: 0,
    transcriptLoaded: false,
    turnCount: 0,
    latestPrompt: '',
    workerJobId: '',
    workerParentSessionId: '',
  );
}

WorkerJob _workerJob({required String agent}) {
  return WorkerJob(
    id: 'job-1',
    kind: 'background',
    sourceSessionId: '',
    sourceTitle: '',
    sessionId: '',
    title: '',
    prompt: '',
    command: '',
    note: '',
    agent: agent,
    model: '',
    effort: '',
    status: '',
    createdAtIso: '',
    updatedAtIso: '',
    completedAtIso: '',
    error: '',
    worktreeBranch: '',
  );
}

AgentOption _antigravityOption({required bool connected}) {
  return AgentOption(
    key: 'antigravity',
    label: 'Antigravity',
    agent: 'antigravity',
    models: const ['Auto'],
    efforts: const ['Default', 'high', 'medium', 'low'],
    defaultModel: 'Auto',
    defaultEffort: 'Default',
    connected: connected,
    local: false,
  );
}

void main() {
  group('Antigravity public client identity (BUILD 26)', () {
    test(
      'the fallback lists Antigravity with the exact defaults, disconnected',
      () {
        final entries = AgentOption.fallbacks.where(
          (o) => o.key == 'antigravity',
        );
        expect(entries, hasLength(1));
        final antigravity = entries.first;
        expect(antigravity.label, 'Antigravity');
        expect(antigravity.agent, 'antigravity');
        expect(antigravity.models, ['Auto']);
        expect(antigravity.efforts, ['Default', 'high', 'medium', 'low']);
        expect(antigravity.defaultModel, 'Auto');
        expect(antigravity.defaultEffort, 'Default');
        expect(antigravity.connected, isFalse);
        expect(antigravity.local, isFalse);
      },
    );

    test('normalizeAgent preserves antigravity rather than folding it into '
        'another client', () {
      expect(normalizeAgent('antigravity'), 'antigravity');
      expect(normalizeAgent('Antigravity'), 'antigravity');
    });

    test('a session labels itself Antigravity, not Claude or Gemini', () {
      final session = _session(agent: 'antigravity');
      expect(session.agentLabel, 'Antigravity');
    });

    test('a worker row labels itself Antigravity', () {
      final job = _workerJob(agent: 'antigravity');
      expect(job.agentLabel, 'Antigravity');
    });

    test('a chat message (usage/Inspect-visible chip) labels itself '
        'ANTIGRAVITY', () {
      const message = CrewsMessage(
        id: 'm1',
        role: 'assistant',
        content: 'hi',
        agent: 'antigravity',
      );
      expect(message.agentLabel, 'ANTIGRAVITY');
    });

    test('relay target recognition names antigravity from its own mention, '
        'not a fallback agent', () {
      expect(
        relayHintedTargetAgent('tell antigravity this: ship it'),
        'antigravity',
      );
    });

    testWidgets('the command palette hint resolves to Antigravity', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    showCommandPalette(context, agent: 'antigravity'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Command for Antigravity'), findsOneWidget);
    });

    test('missing and detected onboarding statuses use the exact approved '
        'text and neither claims Ready', () {
      final missingStatus = onboardingClientStatus(
        _antigravityOption(connected: false),
      );
      expect(missingStatus.kind, ClientSetupKind.missing);
      expect(missingStatus.label, 'Not found · install Antigravity CLI');

      final detectedStatus = onboardingClientStatus(
        _antigravityOption(connected: true),
      );
      expect(detectedStatus.kind, ClientSetupKind.detected);
      expect(detectedStatus.label, 'Found · run agy once to sign in');
      expect(detectedStatus.label.toLowerCase(), isNot(contains('ready')));
    });

    testWidgets('the onboarding client-list surface renders the setup '
        'guidance as visible text', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AntigravitySetupNotice())),
      );
      await tester.pump();

      expect(find.text(antigravitySetupGuidance), findsOneWidget);
    });

    test('a disconnected Antigravity option is excluded from launchable '
        'options; a connected one is included', () {
      final disconnected = _antigravityOption(connected: false);
      final connected = _antigravityOption(connected: true);

      expect(launchableAgentOptions([disconnected]), isEmpty);
      expect(launchableAgentOptions([connected]), [connected]);
    });

    testWidgets('the Antigravity glyph uses the built-in rocket icon with '
        'tooltip Antigravity, never the Claude or Gemini mark', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AgentGlyph(agent: 'antigravity')),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.rocket_launch_outlined), findsOneWidget);
      expect(find.byType(SvgPicture), findsNothing);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, 'Antigravity');
    });
  });
}
