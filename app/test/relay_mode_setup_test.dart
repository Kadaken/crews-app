// Relay Mode phase 1: right-click a project > Relay Mode > pick Architect,
// pick Builder. Source-shape checks for the parts that need a live bridge
// and an actual right-click to click through for real (same reasoning as
// _queueButtonTests in widget_test.dart) plus real checks on the one pure
// piece involved, CrewsSession's new fields.
import 'dart:io';
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  _projectChatSidePersistenceTests();
  _defaultTargetTests();
  _parseRelayReplyTests();
  _relayLogForwardTests();
  _projectListMergedRelayRowTests();
  _projectListDeleteTests();
  _relayForwardSurvivesRestartTests();
  _relaySplitDividerTests();
  _relayOuterChatWidthTests();
  _closeLastTabClearsProjectTests();
  group('CrewsSession carries its Relay role', () {
    test('parses relay_role and relay_partner_session_id from JSON', () {
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 't',
        'agent': 'claude',
        'relay_role': 'architect',
        'relay_partner_session_id': 'b',
      });
      expect(session.relayRole, 'architect');
      expect(session.relayPartnerSessionId, 'b');
    });

    test('an unpaired session has no role, by default', () {
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 't',
        'agent': 'claude',
      });
      expect(session.relayRole, '');
      expect(session.relayPartnerSessionId, '');
    });

    test('withRelay patches relayRole/relayPartnerSessionId without '
        'disturbing anything else about the session', () {
      // Reported 2026-09-10: "I didn't notice a difference in the relay
      // chat stack." Root cause: /session/relay returns no session object,
      // so the client's own copy kept showing relayRole == '' until
      // whatever session-list refresh happened to land next -- the
      // stacked layout, which reads relayRole straight off the session,
      // saw nothing paired yet on its first draw. withRelay lets the
      // pairing flow patch it in locally the instant pairing succeeds.
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 'codeop1',
        'agent': 'codex',
        'model': 'gpt-5.6-sol',
      });
      final patched = session.withRelay(
        role: 'architect',
        partnerSessionId: 'b',
      );
      expect(patched.relayRole, 'architect');
      expect(patched.relayPartnerSessionId, 'b');
      expect(patched.id, session.id);
      expect(patched.title, session.title);
      expect(patched.agent, session.agent);
      expect(patched.model, session.model);
    });
  });

  group('registering/opening a project can jump straight into Relay Mode '
      '(source-shape)', () {
    // Reported 2026-09-10, right after finding Relay Mode required opening
    // a project first and then a SEPARATE right-click to pair it: "when
    // registering or opening a project it should give the option to do so
    // in relay mode."
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('Future<void> _openProjectDialog(');
    final end = source.indexOf('Future<void> _applyProjectOpenResult(');
    final body = source.substring(start, end);

    test('the dialog carries its own relay checkbox state', () {
      expect(body.contains('var relayMode = false;'), isTrue);
      expect(body.contains('Open in Relay Mode'), isTrue);
    });

    test('checking it and confirming carries the choice out of the dialog '
        'instead of a bare project result', () {
      expect(
        body.contains('showDialog<({ProjectOpenResult result, bool relay})>'),
        isTrue,
      );
      // The main Create/Open button pops with the CURRENT checkbox value.
      final createButton = body.indexOf('label: Text(');
      final beforeButton = body.substring(0, createButton);
      expect(beforeButton.contains('relay: relayMode'), isTrue);
    });

    test('a discovered-candidate one-click add honors it too, not just '
        'the main Create/Open button', () {
      // Checking the box before clicking a discovered candidate must take
      // that one project straight into Relay Mode instead of the ordinary
      // "stay open, add another" behaviour.
      final candidatesSection = body.indexOf('candidate.root');
      final mainButtonSection = body.indexOf('label: Text(');
      final candidateBody = body.substring(
        candidatesSection,
        mainButtonSection,
      );
      expect(candidateBody.contains('if (relayMode) {'), isTrue);
      expect(candidateBody.contains('relay: true,'), isTrue);
    });

    test('a checked outcome hands the registered project to '
        '_openRelayModeDialog rather than opening a single chat', () {
      expect(body.contains('if (outcome.relay) {'), isTrue);
      expect(body.contains('await _openRelayModeDialog(project);'), isTrue);
      expect(
        body.contains(
          'await _applyProjectOpenResult(result, selectSession: false);',
        ),
        isTrue,
      );
    });
  });

  group('the setup dialog and its wiring (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('right-clicking a project offers Relay Mode', () {
      final start = source.indexOf('class _ProjectRow');
      final body = source.substring(start, start + 3200);
      expect(body.contains("value: 'relay'"), isTrue);
      expect(body.contains('Relay Mode'), isTrue);
    });

    test('choosing it opens the role picker and pairs both sides in one '
        'bridge call', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 2200);
      expect(body.contains('_RelayModeDialog'), isTrue);
      expect(body.contains('_bridge.pairRelay('), isTrue);
      expect(
        body.contains('architectId == builderId'),
        isTrue,
        reason: 'must refuse to pair a chat with itself',
      );
    });

    test('pairing patches relayRole into the local session copies before '
        'the project view is selected', () {
      // Reported 2026-09-10: "I didn't notice a difference in the relay
      // chat stack." /session/relay returns no session object, so without
      // this patch the client's own _sessions kept relayRole == '' until
      // some later refresh -- the stacked layout, which reads relayRole
      // straight off each session, saw nothing paired yet on its first
      // draw.
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 5200);
      final pairCall = body.indexOf('_bridge.pairRelay(');
      final patchCall = body.indexOf('withRelay(role:');
      final selectCall = body.indexOf('_selectProjectRoot(root)');
      expect(pairCall, greaterThan(-1));
      expect(patchCall, greaterThan(-1));
      expect(selectCall, greaterThan(-1));
      expect(
        pairCall < patchCall && patchCall < selectCall,
        isTrue,
        reason:
            'the local session must be patched after pairing succeeds but before the project view is selected',
      );
    });

    test('a new participant opens with no agent picked, not a default', () {
      // Reported 2026-09-10: "instead of claude and codex being pre
      // selected, have it say 'choose'." Reversed the earlier
      // Claude-directs/Codex-builds default -- both roles now open blank.
      final start = source.indexOf('class _RelayModeDialogState');
      final body = source.substring(start, start + 450);
      expect(body.contains("String _architectAgent = '';"), isTrue);
      expect(body.contains("String _builderAgent = '';"), isTrue);
      expect(
        body.contains('_preferredAgentKey'),
        isFalse,
        reason: 'no default-agent fallback left to pick from',
      );
    });

    test('the setup screen opens with just who — a tappable Agent trigger '
        'per role, no Model/Effort fields in the layout at all', () {
      final start = source.indexOf('Widget _roleSection');
      final body = source.substring(start, start + 3900);
      expect(body.contains("labelText: 'Agent'"), isTrue);
      expect(
        body.contains('agentKey.isEmpty') && body.contains("? 'Choose'"),
        isTrue,
        reason: 'the trigger must read as unchosen, not default to an agent',
      );
      expect(
        body.contains('Use an existing chat instead'),
        isTrue,
        reason:
            'reusing an existing chat must still be reachable, just not the default',
      );
      expect(
        body.contains("title: 'Model'"),
        isFalse,
        reason: 'Model is a cascading menu now, never a field in this section',
      );
      expect(
        body.contains("title: 'Effort'"),
        isFalse,
        reason: 'Effort is a cascading menu now, never a field in this section',
      );
    });

    test('Agent, Model and Effort are all cascading menus this class owns '
        'itself, not showMenu (which closes on pick and can\'t stay open '
        'beside another)', () {
      // Reported 2026-09-10: "make sure all menus are visible as they are
      // clicked... while that agent menu remains visible a new menu pops
      // up to the right." showMenu is modal by design -- it always closes
      // the moment something's picked -- so keeping an earlier menu open
      // alongside a later one needed plain OverlayEntry objects this class
      // manages and positions itself.
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 5400);
      expect(body.contains('OverlayEntry('), isTrue);
      expect(
        body.contains('showMenu'),
        isFalse,
        reason: 'showMenu cannot keep two menus open at once',
      );
      expect(body.contains("title: 'Agent'"), isTrue);
      expect(body.contains("title: 'Model'"), isTrue);
      expect(body.contains("title: 'Effort'"), isTrue);
      expect(
        body.contains('overlay.insert(entry)'),
        isTrue,
        reason: 'entries must actually be inserted into the Overlay to render',
      );
    });

    test('the cascade is rebuilt from scratch on every pick, so going back '
        'to a different Agent (or Model) recomputes everything after it', () {
      final start = source.indexOf('void _onArchitectAgentPicked');
      final body = source.substring(start, start + 500);
      expect(
        body.contains('_architectLevel = _modelsFor(value).length > 1 ? 1 : 2'),
        isTrue,
        reason:
            'level is recomputed from the newly picked agent, not incremented',
      );
      expect(
        body.contains('_rebuildArchitectCascade();'),
        isTrue,
        reason:
            'a fresh pick must redraw the whole cascade, dropping anything stale',
      );
    });

    test('each menu opens a small, fixed gap to the right of the last -- '
        'connected, not a long mouse trip', () {
      // Reported 2026-09-10: "it should be connected so I don't have to
      // travel far with the mouse... after selecting a model an effort
      // menu opens again to the right, slightly."
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 3900);
      expect(body.contains('_cascadeMenuWidth + _cascadeGap'), isTrue);
      expect(body.contains('static const _cascadeMenuWidth'), isFalse);
    });

    test('the cascade anchors to the Agent field\'s LEFT edge, not its '
        'right, so it opens where the label reads instead of off the '
        'dialog\'s far side', () {
      // Reported 2026-09-10 with a screenshot: the Agent field spans
      // nearly the whole dialog width, so anchoring to its right edge put
      // the whole cascade past the dialog's own edge -- "the first
      // dropdown menu should occur directly where it says agent, not to
      // the right of the entire relay mode box, and the others should
      // move over with it."
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 1900);
      expect(body.contains('fieldBottomLeft'), isTrue);
      expect(
        body.contains('box.size.width, 0'),
        isFalse,
        reason: 'must not still be anchored to the field\'s right edge',
      );
    });

    test('the Agent menu drops down below its own field instead of '
        'hovering directly over it', () {
      // Reported 2026-09-10, right after the left-edge fix shipped: "have
      // it actually drop down the menu, starting from there. Right now it
      // looks tacky having it just hover over it."
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 1900);
      expect(
        body.contains('Offset(0, box.size.height)'),
        isTrue,
        reason: 'must anchor to the field\'s bottom edge, not its top',
      );
      expect(
        body.contains('Offset(0, 0)'),
        isFalse,
        reason:
            'anchoring to the field\'s top is what made it sit on top of the field',
      );
    });

    test('cascade menus are compact, not wide with empty space', () {
      // Reported 2026-09-10: "make those menus less wide so they don't
      // stick out so far. make things more compact." Narrowed again once
      // the Agent menu started dropping down instead of hovering: "reduce
      // the width of that dropdown menu as well so it doesn't look out of
      // place when it drops down."
      final start = source.indexOf('static const _cascadeMenuWidth');
      final body = source.substring(start, start + 80);
      expect(body.contains('= 120.0'), isTrue);
    });

    test('each menu overlaps the one before it, for a layered look', () {
      // Reported 2026-09-10, with a screenshot of the three menus sitting
      // fully separate: "have the menu actually slightly overlap the
      // other menu... let's give it some dynamic look."
      final start = source.indexOf('static const _cascadeGap');
      final body = source.substring(start, start + 60);
      expect(
        body.contains('= -32.0'),
        isTrue,
        reason: 'a negative gap pulls each menu left, into the one before it',
      );
    });

    test('each menu steps down to line up with the row that was picked in '
        'the one before it, not the top of the cascade', () {
      // Reported 2026-09-10: "the next menu steps down to the right so
      // that it begins where the client was picked... if you click claude
      // code... the model subject line is in line with claude code."
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 5000);
      expect(
        body.contains('agentIndex * _cascadeRowHeight'),
        isTrue,
        reason:
            "Model's top must shift down by the picked Agent row's own offset",
      );
      expect(
        body.contains('modelIndex * _cascadeRowHeight'),
        isTrue,
        reason:
            "Effort's top must shift down by the picked Model row's own offset",
      );
    });

    test('menu rows render at the exact heights the offset math assumes', () {
      final start = source.indexOf('Widget _cascadeMenuBox');
      final body = source.substring(start, start + 2200);
      expect(body.contains('height: _cascadeHeaderHeight'), isTrue);
      expect(body.contains('height: _cascadeDividerHeight'), isTrue);
      expect(body.contains('height: _cascadeRowHeight'), isTrue);
    });

    test('tapping outside the cascade closes it without picking further', () {
      final start = source.indexOf('void _rebuildCascade(');
      final body = source.substring(start, start + 2700);
      expect(body.contains('HitTestBehavior.opaque'), isTrue);
      expect(
        body.contains('onTap: closeThis'),
        isTrue,
        reason: 'the barrier must be able to dismiss the whole cascade',
      );
    });

    test('the collapsed summary has an edit affordance that reopens the '
        'same cascade', () {
      final start = source.indexOf('Widget _roleSection');
      final body = source.substring(start, start + 3600);
      expect(
        body.contains("relay-edit-\${label.toLowerCase()}"),
        isTrue,
        reason: 'a finished role must still be correctable before Start',
      );
      expect(body.contains('Icons.edit_outlined'), isTrue);
      expect(body.contains('onPressed: onOpenPicker'), isTrue);
    });

    test('Architect and Builder each own a fully separate cascade -- '
        'entries, level, and handlers', () {
      expect(source.contains('void _openArchitectPicker()'), isTrue);
      expect(source.contains('void _openBuilderPicker()'), isTrue);
      expect(source.contains('List<OverlayEntry> _architectCascade'), isTrue);
      expect(source.contains('List<OverlayEntry> _builderCascade'), isTrue);
      expect(source.contains('onOpenPicker: _openArchitectPicker'), isTrue);
      expect(source.contains('onOpenPicker: _openBuilderPicker'), isTrue);
    });

    test('closing the dialog cleans up any cascade entries left open, '
        'rather than leaking floating menus', () {
      final start = source.indexOf('class _RelayModeDialogState');
      final body = source.substring(start, start + 4400);
      final dispose = body.indexOf('void dispose()');
      expect(dispose, greaterThan(-1));
      final disposeBody = body.substring(dispose, dispose + 100);
      expect(disposeBody.contains('_removeArchitectCascade();'), isTrue);
      expect(disposeBody.contains('_removeBuilderCascade();'), isTrue);
    });

    test('the whole setup is one screen — Architect and Builder both visible, '
        'one Start button, no Continue/Back wizard', () {
      final start = source.indexOf('class _RelayModeDialogState');
      final body = source.substring(start, start + 28000);
      expect(body.contains('Choose an Architect and a Builder.'), isTrue);
      expect(
        body.contains('int _step'),
        isFalse,
        reason:
            'picking an agent inline replaced the separate step, not moved it',
      );
      expect(body.contains("child: const Text('Start')"), isTrue);
      expect(body.contains("Text('Continue')"), isFalse);
    });

    test('the resolved chat is actually created with the chosen model, not '
        'a hardcoded default', () {
      final start = source.indexOf('Future<String?> _resolveRelayParticipant');
      final body = source.substring(start, start + 1200);
      expect(
        body.contains('model: model,'),
        isTrue,
        reason:
            'must use the model the dialog returned, not option.defaultModel',
      );
      expect(body.contains('model: option.defaultModel,'), isFalse);
    });

    test('candidates for the picker come from the same-project rule, not '
        'every session everywhere', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 600);
      expect(body.contains('sessionsForProjectRoot('), isTrue);
    });

    test('a new participant\'s title is made unique among this project\'s '
        'existing chats before it is created', () {
      // Reported 2026-09-10, from a screenshot of the Acquire Hand Off
      // picker listing "Fedora Auto Clicker — Builder" four times over:
      // "why every one of these say architect and builder are those all
      // different chats? whats going on here? this is sloppy." They were
      // different chats -- the fixed literal title with no uniqueness
      // check is what made them indistinguishable.
      final start = source.indexOf('Future<String?> _resolveRelayParticipant');
      final body = source.substring(start, start + 1200);
      expect(body.contains('nextFreeSessionTitle('), isTrue);
      expect(
        body.contains("title: '\${project.label} — \$roleLabel',"),
        isFalse,
      );
    });
  });

  group('nextFreeSessionTitle', () {
    test('a title nothing else on the project holds is used as-is', () {
      expect(
        nextFreeSessionTitle('Codeop — Architect', []),
        'Codeop — Architect',
      );
    });

    test('a collision gets numbered starting at 2', () {
      expect(
        nextFreeSessionTitle('Codeop — Architect', ['Codeop — Architect']),
        'Codeop — Architect 2',
      );
    });

    test('numbering skips past every collision already taken', () {
      expect(
        nextFreeSessionTitle('Codeop — Architect', [
          'Codeop — Architect',
          'Codeop — Architect 2',
          'Codeop — Architect 3',
        ]),
        'Codeop — Architect 4',
      );
    });

    test('a DIFFERENT title on the same project never collides', () {
      expect(
        nextFreeSessionTitle('Codeop — Builder', ['Codeop — Architect']),
        'Codeop — Builder',
      );
    });
  });

  group('handoffSourceCandidates', () {
    // Reported 2026-09-10, after 12 leftover chats from repeated Relay
    // testing piled up on one project: "I have all these different chats
    // popping up when pressing acquire hand off... this is a huge waste of
    // resources and bloat in the app and confuses me. We need to eliminate
    // all of those that weren't created by relay and hone in on which
    // chat I need to get a hand off from." A relay-created chat is
    // plumbing, not a real conversation worth pulling a summary from.
    CrewsSession session({required String id, String relayRole = ''}) =>
        CrewsSession.fromJson({
          'id': id,
          'title': id,
          'agent': 'claude',
          'relay_role': relayRole,
        });

    test('a relay-created chat is never offered as a handoff source', () {
      final real = session(id: 'real');
      final architect = session(id: 'a', relayRole: 'architect');
      final builder = session(id: 'b', relayRole: 'builder');
      final result = handoffSourceCandidates([real, architect, builder]);
      expect(result.map((s) => s.id), ['real']);
    });

    test('with nothing but relay chats, nothing is offered at all', () {
      final architect = session(id: 'a', relayRole: 'architect');
      expect(handoffSourceCandidates([architect]), isEmpty);
    });

    test('several real chats are all still offered', () {
      final a = session(id: 'a');
      final b = session(id: 'b');
      expect(handoffSourceCandidates([a, b]).map((s) => s.id), ['a', 'b']);
    });
  });

  group('relayPairForProjectRoot', () {
    // Reported 2026-09-10, after a first attempt reused the generic
    // split-view feature for Relay Mode's layout: "it does not simply
    // replace the old project chat box. It covers the entire project
    // area... This should look EXACTLY like the original project section
    // but with two chats stacked instead of one stack solo." Finding the
    // pair has to work from the project alone -- independent of which tab
    // happens to be active, and independent of the split-view feature
    // entirely.
    CrewsSession session({
      required String id,
      required String agent,
      String projectRoot = '',
      String relayRole = '',
      String relayPartnerSessionId = '',
    }) => CrewsSession.fromJson({
      'id': id,
      'title': id,
      'agent': agent,
      'project_root': projectRoot,
      'relay_role': relayRole,
      'relay_partner_session_id': relayPartnerSessionId,
    });

    test('finds the paired Architect and Builder for a project', () {
      final sessions = [
        session(
          id: 'a',
          agent: 'codex',
          projectRoot: '/repo',
          relayRole: 'architect',
          relayPartnerSessionId: 'b',
        ),
        session(
          id: 'b',
          agent: 'claude',
          projectRoot: '/repo',
          relayRole: 'builder',
          relayPartnerSessionId: 'a',
        ),
      ];
      final pair = relayPairForProjectRoot(sessions, '/repo');
      expect(pair, isNotNull);
      expect(pair!.$1.id, 'a');
      expect(pair.$2.id, 'b');
    });

    test('a project with no Relay pairing returns null', () {
      final sessions = [session(id: 'a', agent: 'codex', projectRoot: '/repo')];
      expect(relayPairForProjectRoot(sessions, '/repo'), isNull);
    });

    test('a Relay pair belonging to a DIFFERENT project is not picked up '
        'here', () {
      final sessions = [
        session(
          id: 'a',
          agent: 'codex',
          projectRoot: '/other-repo',
          relayRole: 'architect',
          relayPartnerSessionId: 'b',
        ),
        session(
          id: 'b',
          agent: 'claude',
          projectRoot: '/other-repo',
          relayRole: 'builder',
          relayPartnerSessionId: 'a',
        ),
      ];
      expect(relayPairForProjectRoot(sessions, '/repo'), isNull);
    });

    test('a one-sided role (partner not actually pointing back) is not a '
        'real pair', () {
      final sessions = [
        session(
          id: 'a',
          agent: 'codex',
          projectRoot: '/repo',
          relayRole: 'architect',
          relayPartnerSessionId: 'c',
        ),
        session(
          id: 'b',
          agent: 'claude',
          projectRoot: '/repo',
          relayRole: 'builder',
          relayPartnerSessionId: 'a',
        ),
      ];
      expect(relayPairForProjectRoot(sessions, '/repo'), isNull);
    });

    // Reported live 2026-09-10: repeated Relay testing on one project (three
    // pairs accumulated across the night) meant Acquire Hand Off deployed
    // correctly to the NEWEST pair (confirmed on the bridge) but the stacked
    // view still read "No messages loaded" for both roles. Root cause: the
    // old loop scanned every architect/builder found for the project and let
    // each later match silently overwrite the one before it -- with no
    // break, whichever pair happened to come LAST in the list won, not the
    // newest one. This reproduces exactly that: an OLDER complete pair
    // listed AFTER a NEWER complete pair for the same project.
    CrewsSession sessionWithTime({
      required String id,
      required String agent,
      required String updatedAt,
      String relayRole = '',
      String relayPartnerSessionId = '',
    }) => CrewsSession.fromJson({
      'id': id,
      'title': id,
      'agent': agent,
      'project_root': '/repo',
      'relay_role': relayRole,
      'relay_partner_session_id': relayPartnerSessionId,
      'updated_at': updatedAt,
    });

    test('with more than one pair on the same project, the NEWEST complete '
        'pair wins -- an old loop with no break silently returned '
        'whichever pair scanned last', () {
      final sessions = [
        // Oldest pair, listed first.
        sessionWithTime(
          id: 'old-architect',
          agent: 'codex',
          updatedAt: '2026-09-10T21:26:30-04:00',
          relayRole: 'architect',
          relayPartnerSessionId: 'old-builder',
        ),
        sessionWithTime(
          id: 'old-builder',
          agent: 'claude',
          updatedAt: '2026-09-10T21:26:31-04:00',
          relayRole: 'builder',
          relayPartnerSessionId: 'old-architect',
        ),
        // Newest pair -- the one just paired and handed off to -- listed
        // last, exactly like the live repro.
        sessionWithTime(
          id: 'new-architect',
          agent: 'codex',
          updatedAt: '2026-09-10T23:02:26-04:00',
          relayRole: 'architect',
          relayPartnerSessionId: 'new-builder',
        ),
        sessionWithTime(
          id: 'new-builder',
          agent: 'claude',
          updatedAt: '2026-09-10T23:01:17-04:00',
          relayRole: 'builder',
          relayPartnerSessionId: 'new-architect',
        ),
      ];
      final pair = relayPairForProjectRoot(sessions, '/repo');
      expect(pair, isNotNull);
      expect(pair!.$1.id, 'new-architect');
      expect(pair.$2.id, 'new-builder');
    });
  });

  group('relayPartnerAmongOpenTabs', () {
    // Reported 2026-09-10, right after Relay Mode actually opened: "instead
    // of having TWO tabs there's no point because i see both chats in the
    // same project. instead just have the images at the top in that tab of
    // the two agents I'm using". The tab bar merges a pair into one tile
    // only when BOTH halves are actually open as tabs -- this is what it
    // asks to find that.
    CrewsSession session({
      required String id,
      required String agent,
      String relayRole = '',
      String relayPartnerSessionId = '',
    }) => CrewsSession.fromJson({
      'id': id,
      'title': id,
      'agent': agent,
      'relay_role': relayRole,
      'relay_partner_session_id': relayPartnerSessionId,
    });

    test('finds the partner when both halves are open tabs', () {
      final architect = session(
        id: 'a',
        agent: 'codex',
        relayRole: 'architect',
        relayPartnerSessionId: 'b',
      );
      final builder = session(
        id: 'b',
        agent: 'claude',
        relayRole: 'builder',
        relayPartnerSessionId: 'a',
      );
      expect(
        relayPartnerAmongOpenTabs([architect, builder], architect)?.id,
        'b',
      );
      expect(relayPartnerAmongOpenTabs([architect, builder], builder)?.id, 'a');
    });

    test('an unpaired session has no partner', () {
      final lone = session(id: 'a', agent: 'codex');
      expect(relayPartnerAmongOpenTabs([lone], lone), isNull);
    });

    test('a paired session whose partner tab is closed has no partner '
        'among the open tabs -- it stays a normal, single tab', () {
      final architect = session(
        id: 'a',
        agent: 'codex',
        relayRole: 'architect',
        relayPartnerSessionId: 'b',
      );
      expect(relayPartnerAmongOpenTabs([architect], architect), isNull);
    });

    test('a one-sided pointer (partner does not point back) is not a real '
        'pair here either', () {
      final architect = session(
        id: 'a',
        agent: 'codex',
        relayRole: 'architect',
        relayPartnerSessionId: 'b',
      );
      final stray = session(id: 'b', agent: 'claude');
      expect(relayPartnerAmongOpenTabs([architect, stray], architect), isNull);
    });
  });

  group('the tab bar merges a Relay pair into one tile (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('class _TopBar extends StatelessWidget');
    final end = source.indexOf('class _WorkspaceTab extends StatelessWidget');
    final body = source.substring(start, end);

    test('a Builder whose partner is also open renders nothing of its '
        'own -- the Architect draws one merged tile for both', () {
      expect(body.contains('hiddenBuilderTab'), isTrue);
      expect(body.contains('SizedBox.shrink()'), isTrue);
    });

    test('the merged tile is RelayWorkspaceTab, not two _WorkspaceTab '
        'widgets', () {
      expect(body.contains('RelayWorkspaceTab('), isTrue);
    });

    test('closing the merged tile closes both underlying sessions', () {
      final relayBranch = body.substring(body.indexOf("== 'architect'"));
      final onCloseBlock = relayBranch.substring(
        0,
        relayBranch.indexOf('final splitLinked'),
      );
      expect(onCloseBlock.contains('onCloseSession(session.id);'), isTrue);
      expect(onCloseBlock.contains('onCloseSession(relayPartner.id);'), isTrue);
    });
  });

  group('RelayWorkspaceTab (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('class RelayWorkspaceTab');
    final end = source.indexOf('class _SplitWorkspaceTabConnector');
    final body = source.substring(start, end);

    test('shows an agent glyph for each role, badged by role rather than '
        'stacked into one', () {
      expect(body.contains('Icons.architecture'), isTrue);
      expect(body.contains('Icons.construction'), isTrue);
      // One shared _roleGlyph helper draws the glyph+badge, called once for
      // each role -- not two copy-pasted blocks.
      expect(body.contains('_roleGlyph(architect.agent'), isTrue);
      expect(body.contains('_roleGlyph(builder.agent'), isTrue);
    });

    test('one close button ends both underlying tabs', () {
      expect(body.contains("tooltip: 'Close both'"), isTrue);
    });
  });

  group('RelayWorkspaceTab keeps the distinguishing suffix visible '
      '(rendered)', () {
    // Reported: four Relay project tabs sharing a name prefix ("Genesis3D
    // Alpha", "...Beta", "...Gamma", "...Delta") all ellipsized before the
    // one word that told them apart, because the only flexible child --
    // the whole project label -- got whatever was left of the tile after
    // two fixed glyph groups and controls.
    //
    // A 276px tile (wide enough to show the FULL shared-prefix label) was
    // tried and rejected: it does not fit four tiles plus the surrounding
    // tab-row furniture in the assigned 1540px width. A 216px tile (the
    // original) was then measured and also rejected: its label area is
    // only 55px, while the fixed final words themselves ("Alpha", "Gamma",
    // "Delta") measure 60px -- wider than the ENTIRE label area, before
    // any prefix is shown at all. The fix keeps the split-label design
    // (flexible ellipsized prefix, fixed unellipsized final word) and
    // widens the tile only as far as the measured suffix requires: 246px,
    // giving an 85px label area -- 60px for the widest required suffix
    // plus roughly 25px of visible prefix -- while four tiles plus normal
    // tab-row furniture (three 8px separators, 22px list padding, a 44px
    // new-tab control) still fit the 1236px width remaining after Crews's
    // sidebar at the assigned 1540px viewport. This is a REAL render, not
    // a source-string assertion.
    const kPostSidebarViewportWidth = 1236.0;
    const kTabSeparatorWidth = 8.0;
    const kListPaddingWidth = 22.0;
    const kNewTabControlWidth = 44.0;

    Widget buildTabRow(List<String> labels) {
      final tabs = <Widget>[
        for (var i = 0; i < labels.length; i++)
          RelayWorkspaceTab(
            architect: CrewsSession.fromJson({
              'id': 'architect-$i',
              'title': 'Architect $i',
              'agent': 'claude',
              'project_root': '/home/user/Projects/${labels[i]}',
            }),
            builder: CrewsSession.fromJson({
              'id': 'builder-$i',
              'title': 'Builder $i',
              'agent': 'codex',
              'project_root': '/home/user/Projects/${labels[i]}',
            }),
            active: i == 0,
            architectWorking: false,
            builderWorking: false,
            architectDoneUnseen: false,
            builderDoneUnseen: false,
            onTap: () {},
            onClose: () {},
          ),
      ];
      return MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: kPostSidebarViewportWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kListPaddingWidth / 2,
              ),
              child: Row(
                children: [
                  for (final tab in tabs) ...[
                    tab,
                    const SizedBox(width: kTabSeparatorWidth),
                  ],
                  const SizedBox(
                    width: kNewTabControlWidth,
                    height: 24,
                    child: ColoredBox(color: Color(0x00000000)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('four merged tabs with a shared name prefix keep every '
        'distinguishing suffix fully visible, with a positive prefix '
        'fragment and no horizontal overflow in the assigned viewport', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1540, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const suffixes = ['Alpha', 'Beta', 'Gamma', 'Delta'];
      final labels = [for (final suffix in suffixes) 'Genesis3D $suffix'];

      await tester.pumpWidget(buildTabRow(labels));
      await tester.pump();

      expect(
        tester.takeException(),
        isNull,
        reason: 'the tab row must not overflow the assigned viewport',
      );

      for (final suffix in suffixes) {
        // The fixed suffix is its own rendered Text node (rendered as
        // " $suffix" beside the flexible prefix), so it must never hit
        // its own ellipsis regardless of how narrow the prefix gets.
        final suffixFinder = find.text(' $suffix');
        expect(
          suffixFinder,
          findsOneWidget,
          reason:
              'distinguishing suffix "$suffix" was not rendered as '
              'its own fixed text node',
        );
        final suffixParagraph = tester.renderObject<RenderParagraph>(
          suffixFinder,
        );
        expect(
          suffixParagraph.didExceedMaxLines,
          isFalse,
          reason:
              'suffix "$suffix" was truncated -- it must always be '
              'fully visible',
        );
      }

      // The shared prefix is still present in the tree with its full,
      // unabbreviated data (Text.data is the real string regardless of
      // visual ellipsis) and gets a genuinely nonzero rendered width --
      // the fix must not delete the prefix, only let it ellipsize.
      final prefixNodes = find.text('Genesis3D');
      expect(prefixNodes, findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        final prefixBox = tester.renderObject(prefixNodes.at(i)) as RenderBox;
        expect(
          prefixBox.size.width,
          greaterThan(0),
          reason:
              'the shared prefix fragment must remain visible, not '
              'be squeezed to zero width',
        );
      }

      // The whole row -- four tiles, their separators, list padding, and
      // the new-tab control -- fits the 1236px post-sidebar viewport.
      final rowBox = tester.renderObject(find.byType(Row).first) as RenderBox;
      expect(rowBox.size.width, lessThanOrEqualTo(kPostSidebarViewportWidth));

      // Both role glyphs still render for every one of the four tabs --
      // the suffix fix must not come at their expense.
      expect(find.byIcon(Icons.architecture), findsNWidgets(4));
      expect(find.byIcon(Icons.construction), findsNWidgets(4));
    });

    testWidgets('a single-word project name still renders safely, with '
        'ordinary end ellipsis and no fixed-suffix split', (tester) async {
      await tester.pumpWidget(buildTabRow(const ['Genesis3D']));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Genesis3D'), findsOneWidget);
    });

    testWidgets(
      'an arbitrarily long final word never overflows the label area -- '
      'it safely ellipsizes instead, leaving the prefix a positive width',
      (tester) async {
        tester.view.physicalSize = const Size(1540, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const label = 'Agent ExtremelyLongDistinguishingSuffix';
        const suffix = 'ExtremelyLongDistinguishingSuffix';

        await tester.pumpWidget(buildTabRow(const [label]));
        await tester.pump();

        expect(
          tester.takeException(),
          isNull,
          reason:
              'an unusually long final word must ellipsize safely, '
              'never overflow the label area',
        );

        final prefixBox = tester.renderObject(find.text('Agent')) as RenderBox;
        expect(
          prefixBox.size.width,
          greaterThanOrEqualTo(8),
          reason:
              'the prefix must keep its small reserved allocation even '
              'when the suffix is unusually long',
        );

        final suffixFinder = find.text(' $suffix');
        expect(suffixFinder, findsOneWidget);
        final suffixBox = tester.renderObject(suffixFinder) as RenderBox;
        final suffixParagraph = tester.renderObject<RenderParagraph>(
          suffixFinder,
        );
        expect(
          suffixBox.size.width,
          lessThanOrEqualTo(85 - 8),
          reason:
              'the suffix must be bounded to the label area remainder, '
              'not rendered at its full unconstrained width',
        );
        expect(
          suffixParagraph.didExceedMaxLines,
          isTrue,
          reason:
              'a deliberately overlong suffix is expected to '
              'ellipsize -- this is the one case allowed to',
        );
      },
    );
  });

  group('Relay Mode\'s layout lives inside the project section '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    // Reported 2026-09-10, live: "it does not simply replace the old
    // project chat box. It covers the entire project area. It also puts
    // both messaging boxes at the bottom, and stacks the conversation
    // window. This is not user friendly. We need to separate them
    // entirely... they each get their own chat box and message input
    // box... This shouldn't take up the full screen and shouldn't have
    // work log workers delegate spawned artifacts terminal memory and
    // inspect. Those belong to basic conversations."
    test('the old split-view-based mechanism is gone entirely', () {
      expect(source.contains('_StackedConversationView'), isFalse);
      expect(source.contains('_StackedComposerDock'), isFalse);
      expect(source.contains('relayStacked'), isFalse);
    });

    test('_ProjectWorkspaceView can have its whole chat column replaced, '
        'so the tree/viewer/chrome around it never has to change', () {
      final start = source.indexOf('class _ProjectWorkspaceView');
      final body = source.substring(start, start + 2100);
      expect(body.contains('final Widget? chatOverride;'), isTrue);
    });

    test('the override, when set, wins over the ordinary single-chat '
        'column', () {
      final start = source.indexOf('final chatBody =');
      final body = source.substring(start, start + 200);
      expect(body.contains('widget.chatOverride ??'), isTrue);
    });

    test('_RelayStackedChatColumn is two full, self-contained chat boxes '
        '-- own header, own chat, own composer each -- not the split-view '
        'panes', () {
      final start = source.indexOf('class _RelayStackedChatColumn');
      final body = source.substring(start, start + 3800);
      expect(body.contains('final Widget architectChat;'), isTrue);
      expect(body.contains('final Widget architectComposer;'), isTrue);
      expect(body.contains('final Widget builderChat;'), isTrue);
      expect(body.contains('final Widget builderComposer;'), isTrue);
      expect(
        body.contains('_ProjectPaneSeam.headerHeight'),
        isTrue,
        reason:
            'must match the tree/viewer header height, same seam _ProjectChatColumn already lines up with',
      );
    });

    test('the stacked column is built from _Conversation, the same widget '
        'a normal project chat uses -- not the lighter split-view pane', () {
      final start = source.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final body = source.substring(start, start + 4300);
      expect(body.contains('_RelayStackedChatColumn('), isTrue);
      expect(body.contains('architectChat: _Conversation('), isTrue);
      expect(body.contains('builderChat: _Conversation('), isTrue);
      // Reported 2026-09-10, a later round: "both send button on the chat
      // now belong just to the user. and both should be pointing up." The
      // down-arrow (once meant to say "this goes down to Builder") no
      // longer applies now that forwarding moved off the composer
      // entirely -- both composers use the same plain up-arrow.
      final architectSend = body.indexOf(
        'architectComposer: _relayComposerFor(',
      );
      final builderSend = body.indexOf('builderComposer: _relayComposerFor(');
      expect(
        body
            .substring(architectSend, architectSend + 150)
            .contains('sendIcon: Icons.arrow_upward'),
        isTrue,
      );
      expect(
        body
            .substring(builderSend, builderSend + 150)
            .contains('sendIcon: Icons.arrow_upward'),
        isTrue,
      );
    });

    test('pairing lands on the project view, not the split-view machinery', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 5200);
      expect(body.contains('_selectProjectRoot(root);'), isTrue);
      expect(body.contains('_completeSplitSelection'), isFalse);
    });
  });
}

CrewsSession _relaySession({
  required String id,
  required String agent,
  String relayPartnerSessionId = '',
}) => CrewsSession.fromJson({
  'id': id,
  'title': id,
  'agent': agent,
  'relay_partner_session_id': relayPartnerSessionId,
});

void _parseRelayReplyTests() {
  group('parseRelayReply', () {
    // Phase 3 spec, "Crews - relay mode design.md": "Start N" opens a fresh
    // item, "Complete N" closes the partner's. The reply splits into what
    // goes to the other agent and what's for him alone.
    test('a Start reply from the Architect exposes its To Builder block', () {
      final parsed = parseRelayReply(
        'Start 3\n\nTo Builder:\nWire up the new endpoint.\n',
        'architect',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'start');
      expect(parsed.number, 3);
      expect(parsed.toOther, 'Wire up the new endpoint.');
      expect(parsed.toUser, isEmpty);
    });

    test('a Complete reply from the Builder exposes its To Architect '
        'block', () {
      final parsed = parseRelayReply(
        'Complete 3\n\nTo Architect:\nDone, endpoint is live.\n',
        'builder',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'complete');
      expect(parsed.number, 3);
      expect(parsed.toOther, 'Done, endpoint is live.');
    });

    test('a "To you" block never ends up in toOther', () {
      // "if an additional message happens to be part of it... for
      // example a 'user needs to test this' that message should not be
      // part of what's sent to the other agent."
      final parsed = parseRelayReply(
        'Start 4\n\n'
            'To Builder:\n'
            'Ship the migration.\n\n'
            'To you:\n'
            'You should test this locally first.\n',
        'architect',
      );
      expect(parsed, isNotNull);
      expect(parsed!.toOther, 'Ship the migration.');
      expect(parsed.toUser, 'You should test this locally first.');
      expect(
        parsed.toOther.contains('test this locally'),
        isFalse,
        reason: 'the user-only aside must never leak into the relayed text',
      );
    });

    test('a reply with no Start/Complete header is not a Relay reply at '
        'all -- no button, same as a malformed reply today', () {
      final parsed = parseRelayReply(
        'Just a plain reply with no header.',
        'architect',
      );
      expect(parsed, isNull);
    });

    test('multi-line, multi-paragraph content in a block is preserved '
        'whole, not truncated at the first line', () {
      final parsed = parseRelayReply(
        'Start 1\n\n'
            'To Builder:\n'
            'First paragraph.\n'
            '\n'
            'Second paragraph with more detail.\n',
        'architect',
      );
      expect(
        parsed!.toOther,
        'First paragraph.\n\nSecond paragraph with more detail.',
      );
    });

    test('header matching tolerates case and light markdown bolding', () {
      final parsed = parseRelayReply(
        'START 7\n\n**To Builder:**\nGo.\n',
        'architect',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'start');
      expect(parsed.toOther, 'Go.');
    });

    // Reported live 2026-09-11: a real Builder reply put the content right
    // on the SAME line as the header -- "To Architect: The badge test
    // task was already finished..." -- instead of the header alone on its
    // own line with the content following. The old exact-line match
    // required the header ALONE, so this whole reply silently parsed as
    // toOther EMPTY: no candidate, no forward button, and no sign
    // anything had gone wrong -- exactly the kind of invisible failure
    // Relay Mode has hit and fixed before.
    test('content on the SAME line as the header, after the colon, is '
        'still picked up -- not just content on the FOLLOWING line', () {
      final parsed = parseRelayReply(
        'Complete 1\n'
            'To Architect: The badge test task was already finished and '
            'reported. Nothing new to report since then.',
        'builder',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'complete');
      expect(
        parsed.toOther,
        'The badge test task was already finished and reported. Nothing '
        'new to report since then.',
      );
    });

    test('inline header content and following lines both end up in the '
        'same block, not just the inline part', () {
      final parsed = parseRelayReply(
        'Start 4\n'
            'To Builder: First line inline.\n'
            'Second line follows normally.\n',
        'architect',
      );
      expect(
        parsed!.toOther,
        'First line inline.\nSecond line follows normally.',
      );
    });

    test('a Builder reply looks for "To Architect", not "To Builder" -- '
        'the header that matches depends on which role is writing', () {
      final parsed = parseRelayReply(
        'Start 2\n\nTo Builder:\nWrong header for a Builder reply.\n',
        'builder',
      );
      expect(
        parsed!.toOther,
        isEmpty,
        reason: 'a Builder addresses the Architect, never itself',
      );
    });

    // Reported live 2026-09-13: stream_claude() folds each visible working
    // message into the same buffer this parser receives, so a real final
    // reply can carry narration ahead of its protocol marker. Requiring
    // the marker on the FIRST line made a valid handoff invisible whenever
    // narration preceded it -- no candidate, no Send to Architect button.
    test('working narration ahead of the final marker does not hide a '
        'valid handoff -- the LAST marker line wins', () {
      final parsed = parseRelayReply(
        'No import file yet...\n'
            'Import succeeded...\n'
            'Verified...\n'
            'Complete 1\n\n'
            'To Architect:\n'
            'The exact handoff text.\n',
        'builder',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'complete');
      expect(parsed.number, 1);
      expect(parsed.toOther, 'The exact handoff text.');
      for (final narrationLine in [
        'No import file yet...',
        'Import succeeded...',
        'Verified...',
      ]) {
        expect(
          parsed.toOther.contains(narrationLine),
          isFalse,
          reason: 'working narration must never enter the forwarded payload',
        );
      }
    });

    test('an earlier valid marker and addressed block inside the '
        'narration is superseded -- only the FINAL marker/block is '
        'forwarded', () {
      final parsed = parseRelayReply(
        'Start 1\n\n'
            'To Architect:\n'
            'An earlier, now-superseded handoff.\n\n'
            'Verified the earlier plan needed a change...\n'
            'Complete 1\n\n'
            'To Architect:\n'
            'The exact final handoff text.\n',
        'builder',
      );
      expect(parsed, isNotNull);
      expect(parsed!.kind, 'complete');
      expect(parsed.number, 1);
      expect(parsed.toOther, 'The exact final handoff text.');
      expect(
        parsed.toOther.contains('now-superseded'),
        isFalse,
        reason:
            'an earlier addressed block must never leak into the final '
            'forwarded payload',
      );
    });
  });
}

void _relayLogForwardTests() {
  // 2026-09-11 handoff, "NEXT TASK": forwarded Relay replies stop costing
  // the RECEIVING side full token price every round. Crews writes the full
  // text to RELAY_LOG/ itself and swaps in a short pointer -- confirmed
  // design, his words: "if crews is going to orchestrate it... written into
  // the program automatically", not reliant on any one agent's behavior.
  group('relayLogRelativePath', () {
    test('an Architect reply logs to a builder-facing filename', () {
      expect(
        relayLogRelativePath(fromRole: 'architect', number: 24),
        'RELAY_LOG/24-architect-to-builder.md',
      );
    });

    test('a Builder reply logs to an architect-facing filename', () {
      expect(
        relayLogRelativePath(fromRole: 'builder', number: 5),
        'RELAY_LOG/5-builder-to-architect.md',
      );
    });
  });

  group('relayForwardComposerText', () {
    // Reported live 2026-09-11, watching a real forward land as a bare "See
    // RELAY_LOG/... for full detail" with nothing else in it, next to a
    // real example with actual substance visible in the chat: "it needs to
    // advertise more details... not just 'read from codex' -- user needs
    // immediate access to some basics." The first paragraph is the basics;
    // only what comes after it -- what he was never going to read at a
    // glance anyway -- moves behind the pointer.
    test('a short, single-paragraph reply shows in full -- no pointer '
        'needed when there is nothing held back', () {
      final text = relayForwardComposerText(
        kind: 'start',
        number: 24,
        toOther: 'Wire up the new endpoint.',
        relayLogPath: 'RELAY_LOG/24-architect-to-builder.md',
      );
      expect(text, 'Start 24\n\nWire up the new endpoint.');
    });

    test('a multi-paragraph reply shows its first paragraph plus a pointer '
        'for the rest, not a bare pointer alone', () {
      final text = relayForwardComposerText(
        kind: 'start',
        number: 24,
        toOther:
            'The root cause is a sign-inverted offset.\n\n'
            'Trace it through wayland_embed.rs before changing anything.',
        relayLogPath: 'RELAY_LOG/24-architect-to-builder.md',
      );
      expect(
        text,
        'Start 24\n\n'
        'The root cause is a sign-inverted offset.\n\n'
        'See RELAY_LOG/24-architect-to-builder.md for full detail.',
      );
    });

    test('a Complete reply keeps the word "Complete", not "Start"', () {
      final text = relayForwardComposerText(
        kind: 'complete',
        number: 5,
        toOther: 'Done.\n\nMore detail follows here.',
        relayLogPath: 'RELAY_LOG/5-builder-to-architect.md',
      );
      expect(text.startsWith('Complete 5\n\n'), isTrue);
    });
  });

  group('the forward path writes RELAY_LOG before the partner ever sees it '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('confirm-mode staging writes the log and stages the pointer text, '
        'not the raw toOther paragraph', () {
      final start = source.indexOf('void _stageRelayForward({');
      final body = source.substring(start, start + 1050);
      expect(body.contains('_bridge.writeRelayLog('), isTrue);
      expect(body.contains('relayForwardComposerText('), isTrue);
      expect(
        body.contains('.text = parsed.toOther'),
        isFalse,
        reason:
            'the raw paragraph must never land in the composer directly '
            'again -- only the short pointer text does',
      );
    });

    // 2026-09-11: "there is STILL no send to architect or send to builder
    // button. the biggest pain so far... it stonewalls me from talking to
    // it like a person." Root cause: staging used to overwrite the target
    // composer unconditionally -- typing into Builder's box while
    // Architect's reply happened to finish (checked every build, so this
    // could land mid-keystroke) silently erased what he was typing and
    // stole focus. It reads as "the button doesn't work" because pressing
    // Send then sent text he never wrote.
    test('staging never overwrites text the owner already has typed there '
        '-- it skips entirely and leaves it alone', () {
      final start = source.indexOf('void _stageRelayForward({');
      final body = source.substring(start, start + 500);
      final guardIndex = body.indexOf(
        "if (_relayControllerFor(to.id).text.trim().isNotEmpty) {",
      );
      expect(guardIndex, greaterThan(-1));
      final writeIndex = body.indexOf('_bridge.writeRelayLog(');
      expect(
        writeIndex == -1 || guardIndex < writeIndex,
        isTrue,
        reason: 'the guard must run BEFORE any write/mark/overwrite, not after',
      );
      final guardBody = body.substring(guardIndex, guardIndex + 300);
      expect(guardBody.contains('return;'), isTrue);
      expect(
        guardBody.contains('_relayControllerFor(to.id).text ='),
        isFalse,
        reason: 'must not touch the composer text on this path at all',
      );
    });

    // 2026-09-11, the final round: "auto mode should not just have the
    // two talking back and forth endlessly. It should still give the user
    // the send button... confirm mode and auto are similar, it's just one
    // of them lets you edit a message before it commits, and the other
    // auto commits the message." No automatic per-build forwarding is
    // left at all -- _relayForwardControlFor is the only path in, for
    // both modes, and it carries the sending role through regardless of
    // which behavior pressing the button ends up choosing.
    test('the forward button carries the sending role through, whichever '
        'behavior pressing it chooses', () {
      final start = source.indexOf('_relayForwardControlFor({');
      final body = source.substring(start, start + 1900);
      expect(body.contains('fromRole: fromRole'), isTrue);
      expect(body.contains('from: from'), isTrue);
    });
  });
}

void _projectListMergedRelayRowTests() {
  // 2026-09-11: "we should always be given the option to start a new relay
  // pair or new project chat solo. so we need a dedicated list of relay
  // chats just like regular project chats... so if its two claudes then
  // theres two claude logos next to each other." A relay pair should never
  // look like two unrelated solo chats in the expanded project list, and
  // closing its tab should not lose it -- it stays reachable here, same as
  // any solo chat's tab closing does not delete the chat.
  group('a relay pair merges into one row under its expanded project '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('the project chat list dedupes the newest complete pair into '
        'one _ProjectRelayChatRow instead of two _ProjectChatRow rows', () {
      final start = source.indexOf('class _CrewsProjectListState');
      final body = source.substring(start, start + 4900);
      expect(
        body.contains('relayPairForProjectRoot(chats, root)'),
        isTrue,
        reason:
            'must use the SAME pair-resolution function the relay view '
            'itself uses (_activeProjectRelayPair), or the row shown here '
            'could point at a different pair than tapping it opens',
      );
      expect(body.contains('_ProjectRelayChatRow('), isTrue);
      expect(
        body.contains('if (relayRowAdded) continue;'),
        isTrue,
        reason: 'the pair must render as ONE row, not one per session',
      );
    });

    test('tapping the merged row opens the project, which is what makes '
        'the relay view appear for its pair', () {
      final start = source.indexOf('class _CrewsProjectListState');
      final body = source.substring(start, start + 4900);
      final rowStart = body.indexOf('_ProjectRelayChatRow(');
      final rowBody = body.substring(rowStart, rowStart + 1050);
      expect(
        rowBody.contains('widget.onSelectChat == null'),
        isTrue,
        reason: 'must call onSelectChat, same as an ordinary chat row',
      );
      expect(rowBody.contains('project.root'), isTrue);
      expect(rowBody.contains('relayPair.\$1.id'), isTrue);
    });
  });

  group('_ProjectRelayChatRow (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('shows one glyph per role, not one shared agent icon', () {
      final start = source.indexOf('class _ProjectRelayChatRow');
      final body = source.substring(start, start + 2300);
      expect(body.contains("_glyph(architect, 'Architect')"), isTrue);
      expect(body.contains("_glyph(builder, 'Builder')"), isTrue);
      expect(body.contains('AgentGlyph(agent: session.agent'), isTrue);
    });

    test('carries a status dot for each side, not just one', () {
      final start = source.indexOf('class _ProjectRelayChatRow');
      final body = source.substring(start, start + 2300);
      expect(
        'architectWorking'.allMatches(body).length,
        greaterThanOrEqualTo(2),
      );
      expect('builderWorking'.allMatches(body).length, greaterThanOrEqualTo(2));
    });
  });
}

void _projectListDeleteTests() {
  // 2026-09-11: "how do i delete a project chat or relay?" -- the
  // project-nested chat list had no delete affordance on either the solo
  // row or the new merged relay row. Both get a right-click > Delete now,
  // same shape as the project row's own right-click > Relay Mode; a merged
  // relay row deletes both sides in one confirm.
  group(
    'right-click delete on the project-nested chat list (source-shape)',
    () {
      final source = File('lib/main.dart').readAsStringSync();

      test('a shared context-menu helper offers Delete', () {
        final start = source.indexOf('Future<void> _showChatRowDeleteMenu');
        final body = source.substring(start, start + 750);
        expect(body.contains("value: 'delete'"), isTrue);
        expect(body.contains('Delete'), isTrue);
        expect(body.contains("if (selected == 'delete') onDelete();"), isTrue);
      });

      test('a solo chat row right-click routes through the shared menu to '
          'its own onDeleteRequest', () {
        final start = source.indexOf(
          'class _ProjectChatRow extends StatelessWidget',
        );
        final body = source.substring(start, start + 2500);
        expect(body.contains('final VoidCallback? onDeleteRequest;'), isTrue);
        expect(
          body.contains('onSecondaryTapDown: onDeleteRequest == null'),
          isTrue,
        );
        expect(body.contains('_showChatRowDeleteMenu('), isTrue);
      });

      test('the merged relay row right-click routes through the same shared '
          'menu, not a separate one', () {
        final start = source.indexOf(
          'class _ProjectRelayChatRow extends StatelessWidget',
        );
        final body = source.substring(start, start + 2700);
        expect(body.contains('final VoidCallback? onDeleteRequest;'), isTrue);
        expect(
          body.contains('onSecondaryTapDown: onDeleteRequest == null'),
          isTrue,
        );
        expect(body.contains('_showChatRowDeleteMenu('), isTrue);
      });

      test('a solo delete confirms once, deleting only that chat', () {
        final start = source.indexOf('Future<bool> _confirmDeleteDialog');
        final body = source.substring(start, start + 2000);
        final soloStart = body.indexOf(
          'Future<void> _confirmDeleteProjectChat',
        );
        expect(soloStart, greaterThan(-1));
        final soloBody = body.substring(soloStart, soloStart + 400);
        expect(soloBody.contains('if (!ok) return;'), isTrue);
        expect(soloBody.contains('await _deleteSession(session);'), isTrue);
      });

      test('a relay pair delete confirms once, then deletes BOTH sessions '
          '-- not one lookup per role', () {
        final start = source.indexOf('Future<bool> _confirmDeleteDialog');
        final body = source.substring(start, start + 2200);
        final pairStart = body.indexOf('Future<void> _confirmDeleteRelayPair');
        expect(pairStart, greaterThan(-1));
        final pairBody = body.substring(pairStart, pairStart + 450);
        expect(pairBody.contains('if (!ok) return;'), isTrue);
        expect(pairBody.contains('await _deleteSession(architect);'), isTrue);
        expect(pairBody.contains('await _deleteSession(builder);'), isTrue);
        expect(
          pairBody.indexOf('await _deleteSession(architect);') <
              pairBody.indexOf('await _deleteSession(builder);'),
          isTrue,
        );
      });

      test('both delete callbacks are actually wired end to end, from the '
          'project list up to the confirm handlers', () {
        final wiringStart = source.indexOf(
          'onSelectChat: onSelectProjectChat,',
        );
        final wiringBody = source.substring(wiringStart, wiringStart + 250);
        expect(
          wiringBody.contains('onDeleteChat: onDeleteProjectChat,'),
          isTrue,
        );
        expect(
          wiringBody.contains('onDeleteRelayPair: onDeleteRelayPair,'),
          isTrue,
        );

        final outerStart = source.indexOf('busyChatIds: _sendingSessionIds,');
        final outerBody = source.substring(outerStart, outerStart + 450);
        expect(
          outerBody.contains('unawaited(_confirmDeleteProjectChat(session))'),
          isTrue,
        );
        expect(outerBody.contains('unawaited('), isTrue);
        expect(
          outerBody.contains('_confirmDeleteRelayPair(architect, builder)'),
          isTrue,
        );
      });
    },
  );
}

void _relayForwardSurvivesRestartTests() {
  // 2026-09-11: "_relayForwardedKeys" lived only in the running app's
  // memory. Every GUI restart wiped it; on reopen, auto mode re-scanned
  // and found the last finished reply looking unforwarded again, and
  // resent it for real -- a genuine duplicate turn on the partner. One
  // restart cascaded through both sides and actually launched a real
  // desktop app window, unprompted. Fix: disk-persist the mark per
  // session (relay_last_forwarded_key) so a restart can't forget it.
  group('CrewsSession carries relayLastForwardedKey', () {
    test('parses relay_last_forwarded_key from JSON', () {
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 't',
        'agent': 'claude',
        'relay_last_forwarded_key': 'a:complete:14',
      });
      expect(session.relayLastForwardedKey, 'a:complete:14');
    });

    test('defaults to empty when absent, same as an unpaired session', () {
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 't',
        'agent': 'claude',
      });
      expect(session.relayLastForwardedKey, isEmpty);
    });

    test('withRelay preserves it -- pairing must not reset a mark that '
        'already exists', () {
      final session = CrewsSession.fromJson({
        'id': 'a',
        'title': 't',
        'agent': 'claude',
        'relay_last_forwarded_key': 'a:complete:14',
      });
      final patched = session.withRelay(role: 'builder', partnerSessionId: 'b');
      expect(patched.relayLastForwardedKey, 'a:complete:14');
    });
  });

  group('the forward path persists the mark before a restart can lose it '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('confirm-mode staging persists the mark alongside the in-memory '
        'one', () {
      final start = source.indexOf('void _stageRelayForward({');
      final body = source.substring(start, start + 1000);
      expect(
        body.contains(
          '_bridge.markRelayForwarded(sessionId: from.id, key: key)',
        ),
        isTrue,
      );
      expect(body.contains('_relayForwardedKeys.add(key);'), isTrue);
    });

    // 2026-09-11, the final round: "confirm mode and auto are similar,
    // it's just one of them lets you edit a message before it commits,
    // and the other auto commits the message... at the end of every turn
    // you still have the opportunity to send a message of your own."
    // Both persist the mark the same way (_sendRelayForwardNow, auto
    // mode's half of the button, below) -- the only difference left
    // between the two modes is stage-then-separately-send vs. send
    // immediately on the one press.
    test('auto mode\'s send-immediately path persists the mark too, same '
        'as confirm-mode staging does', () {
      // BUILD 52 correction: _sendRelayForwardNow no longer calls
      // _bridge.markRelayForwarded/_relayForwardedKeys.add directly --
      // both now happen inside RelayTransport.deliverPreparedHandoff (the
      // ONE prepared-handoff operation every path shares), reached via
      // the real _BridgeRelayForwardMarker/_StateRelayLiveMarkSink
      // adapters. Proves the call site delegates there, and that those
      // real effects genuinely exist in the shared operation itself.
      final callSiteStart = source.indexOf(
        'Future<void> _sendRelayForwardNow({',
      );
      expect(callSiteStart, greaterThan(-1));
      final callSiteBody = source.substring(callSiteStart, callSiteStart + 900);
      expect(
        callSiteBody.contains('transport.deliverPreparedHandoff('),
        isTrue,
      );
      expect(callSiteBody.contains('forwardMarker:'), isTrue);
      expect(callSiteBody.contains('liveMarkSink:'), isTrue);

      // deliverPreparedHandoff is defined in relay_transport.dart, not
      // main.dart -- checked in its own source there.
      final relayTransportSource = File(
        'lib/relay_transport.dart',
      ).readAsStringSync();
      final operationBodyStart = relayTransportSource.indexOf(
        'Future<RelayDeliveryOutcome> deliverPreparedHandoff({',
      );
      expect(operationBodyStart, greaterThan(-1));
      // BUILD 53 correction: widened from 900 -- the doc comment above the
      // effect order plus the new admission-key computation pushed
      // forwardMarker.markForwarded/liveMarkSink.markForwarded further
      // into the body than before. Still one bounded window, not the
      // whole file.
      final operationBody = relayTransportSource.substring(
        operationBodyStart,
        operationBodyStart + 1400,
      );
      expect(operationBody.contains('forwardMarker.markForwarded('), isTrue);
      expect(operationBody.contains('liveMarkSink.markForwarded('), isTrue);
      expect(operationBody.contains('send.send('), isTrue);
      // BUILD 53 correction: the forwarded mark moves AFTER confirmed
      // admission now -- send.send( must appear before
      // forwardMarker.markForwarded( in this operation's real source.
      expect(
        operationBody.indexOf('send.send(') <
            operationBody.indexOf('forwardMarker.markForwarded('),
        isTrue,
        reason:
            'the forwarded mark must persist only after the send/admission '
            'step, not before it',
      );
    });

    test('no automatic per-build forwarding is left in either mode -- '
        'the old scheduling function is gone, not just unused', () {
      expect(source.contains('void _maybeAutoForwardRelayReply('), isFalse);
      expect(source.contains('Future<void> _autoForwardRelayReply('), isFalse);
    });

    test('the forward button appears in BOTH modes now -- auto no longer '
        'returns null before even checking for a candidate', () {
      final start = source.indexOf('_relayForwardControlFor({');
      final body = source.substring(start, start + 400);
      expect(
        body.contains(
          "if (relaySendModeFromPreferences(_displayPreferences) == 'auto') {",
        ),
        isFalse,
        reason: 'auto mode must not be excluded from getting the button',
      );
      expect(body.contains('_relayForwardCandidate(from, fromRole)'), isTrue);
    });

    test('pressing the button branches on the mode -- auto sends '
        'immediately, confirm stages for review', () {
      final start = source.indexOf('_relayForwardControlFor({');
      final body = source.substring(start, start + 1900);
      final isAutoIndex = body.indexOf(
        "final isAuto = relaySendModeFromPreferences(_displayPreferences) == 'auto';",
      );
      final sendNowIndex = body.indexOf('_sendRelayForwardNow(');
      final stageIndex = body.indexOf('_stageRelayForward(');
      expect(isAutoIndex, greaterThan(-1));
      expect(sendNowIndex, greaterThan(-1));
      expect(stageIndex, greaterThan(-1));
      expect(isAutoIndex < sendNowIndex, isTrue);
      expect(isAutoIndex < stageIndex, isTrue);
    });
  });

  group('CrewsBridge.markRelayForwarded (source-shape)', () {
    test('posts session_id and key to /session/relay-forwarded', () {
      final source = File('lib/bridge.dart').readAsStringSync();
      final start = source.indexOf('Future<void> markRelayForwarded({');
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 350);
      expect(body.contains("_postJson('/session/relay-forwarded', {"), isTrue);
      expect(body.contains("'session_id': sessionId,"), isTrue);
      expect(body.contains("'key': key,"), isTrue);
    });
  });

  // 2026-09-11: "BUILDER: No messages loaded" on a fresh restart with a
  // relay pair open. _messagesForSession only auto-loads the ACTIVE
  // session; the partner falls back to a cache nothing ever proactively
  // filled for a relay pair -- so it showed the empty state every time
  // the partner wasn't already cached from an unrelated earlier visit.
  group('the relay partner pane loads its own content (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('both sides of the pair are checked, not just the inactive one '
        'naively -- the active session is skipped since it already has a '
        'live source', () {
      final start = source.indexOf('void _maybeLoadRelayPartnerContent(');
      final body = source.substring(start, start + 550);
      expect(
        body.contains('for (final session in [architect, builder])'),
        isTrue,
      );
      expect(
        body.contains('if (session.id == _activeSessionId) continue;'),
        isTrue,
      );
      expect(
        body.contains(
          'if (_sessionContentCache.containsKey(session.id)) continue;',
        ),
        isTrue,
        reason:
            'must not re-fetch a session already cached from a normal tab-open',
      );
      expect(
        body.contains(
          'if (_relayPartnerContentLoading.contains(session.id)) continue;',
        ),
        isTrue,
        reason:
            'must not fire a second fetch while the first is still in flight',
      );
    });

    test('the fetch writes into the SAME cache _messagesForSession reads, '
        'fetching all three of messages/workLog/artifacts together', () {
      final start = source.indexOf('Future<void> _loadRelayPartnerContent(');
      final body = source.substring(start, start + 800);
      expect(body.contains('_bridge.messages(sessionId)'), isTrue);
      expect(body.contains('_bridge.workLog(sessionId)'), isTrue);
      expect(body.contains('_bridge.artifacts(sessionId)'), isTrue);
      expect(body.contains('_sessionContentCache[sessionId] = ('), isTrue);
      expect(
        body.contains('_relayPartnerContentLoading.remove(sessionId);'),
        isTrue,
        reason:
            'the in-flight guard must clear even on failure, or a '
            'transient error would wedge that session forever',
      );
    });

    // 2026-09-11: automatic per-build forwarding is gone entirely (see
    // "no automatic per-build forwarding is left" above) -- only the two
    // side effects that were never about dispatching a message live here.
    test('wired into the same once-per-build spot as the other relay-pair '
        'side effect', () {
      final start = source.indexOf('if (relayPair != null) {');
      final body = source.substring(start, start + 250);
      expect(
        body.contains('_maybeAutoForwardRelayReply('),
        isFalse,
        reason: 'no automatic forwarding belongs here anymore',
      );
      expect(
        body.contains('_maybeRefreshRelayUsageLimits(relayPair.\$1'),
        isTrue,
      );
      expect(
        body.contains('_maybeLoadRelayPartnerContent(relayPair.\$1'),
        isTrue,
      );
    });
  });
}

void _relaySplitDividerTests() {
  // 2026-09-11: "whenever it opens its opens with both chats compressed...
  // let it open with however the user closed it last. but default if for
  // whatever reason that gets reset should be fully open." Side by side had
  // no resizable divider at all before this -- both columns were always
  // locked to an even split.
  group('relaySplitFractionFromPreferences', () {
    test('defaults to an even split -- "fully open" on both sides -- when '
        'nothing is saved', () {
      expect(relaySplitFractionFromPreferences(const {}), 0.5);
    });

    test('reads back a saved fraction', () {
      expect(
        relaySplitFractionFromPreferences({'relay_split_fraction': 0.62}),
        0.62,
      );
    });

    // 2026-09-11, same evening: "the send button doesn't appear... it
    // stonewalls me." A pane dragged too narrow let the composer's own
    // stop/send button row overflow off the visible edge instead of
    // shrinking -- the clamp tightened from 0.25-0.75 to 0.32-0.68 so
    // neither side can get that narrow in the first place.
    test('clamps an out-of-range value rather than letting one side get '
        'narrow enough to overflow its own composer buttons', () {
      expect(
        relaySplitFractionFromPreferences({'relay_split_fraction': 0.95}),
        0.68,
      );
      expect(
        relaySplitFractionFromPreferences({'relay_split_fraction': 0.02}),
        0.32,
      );
    });

    test('a malformed stored value falls back to even, not a crash', () {
      expect(
        relaySplitFractionFromPreferences({'relay_split_fraction': 'wide'}),
        0.5,
      );
    });
  });

  group('the side-by-side divider is actually draggable (source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('the divider has a real drag handler, not just a static bar', () {
      final start = source.indexOf(
        'Widget _draggableDivider(double totalWidth)',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 750);
      expect(body.contains('onHorizontalDragUpdate:'), isTrue);
      expect(body.contains('onHorizontalDragEnd:'), isTrue);
      expect(body.contains('onSplitDragUpdate('), isTrue);
      expect(body.contains('onSplitDragEnd()'), isTrue);
      expect(
        body.contains('SystemMouseCursors.resizeColumn'),
        isTrue,
        reason: 'must look draggable on hover, not just behave that way',
      );
    });

    test('dragging flips sign when swapped -- the fraction tracks the '
        'ARCHITECT session, not whichever side is visually on the left', () {
      final start = source.indexOf(
        'Widget _draggableDivider(double totalWidth)',
      );
      final body = source.substring(start, start + 750);
      expect(body.contains('swapped ? -deltaFraction : deltaFraction'), isTrue);
    });

    test('both columns are sized off the same fraction, architect plus '
        'builder always summing to a whole share', () {
      final start = source.indexOf(
        'final architectFlex = (splitFraction * 1000)',
      );
      final body = source.substring(start, start + 2700);
      expect(
        body.contains('final builderFlex = 1000 - architectFlex;'),
        isTrue,
      );
      expect(body.contains('flex: architectFlex,'), isTrue);
      expect(body.contains('flex: builderFlex,'), isTrue);
      expect(
        body.contains(
          'final divider = _draggableDivider(constraints.maxWidth);',
        ),
        isTrue,
        reason:
            'the drag delta must be measured against the REAL available '
            'width, not a guessed constant',
      );
    });

    test('the split is wired end to end -- state, live drag update, and '
        'the persist-on-release call', () {
      expect(source.contains('double? _relaySplitDragOverride;'), isTrue);
      final getterStart = source.indexOf('double get _relaySplitFraction =>');
      expect(getterStart, greaterThan(-1));
      final getterBody = source.substring(getterStart, getterStart + 150);
      expect(getterBody.contains('_relaySplitDragOverride ??'), isTrue);
      expect(
        getterBody.contains(
          'relaySplitFractionFromPreferences(_displayPreferences)',
        ),
        isTrue,
      );
      final endStart = source.indexOf('Future<void> _onRelaySplitDragEnd()');
      expect(endStart, greaterThan(-1));
      final endBody = source.substring(endStart, endStart + 900);
      expect(endBody.contains("'relay_split_fraction': fraction"), isTrue);
      expect(endBody.contains('_bridge.savePreferences('), isTrue);
    });

    // 2026-09-11: "if we are able to resize the chats independently the
    // swap buttons need to go with the bar, currently they just remain in
    // the center awkwardly." True center was only ever correct back when
    // the divider couldn't move.
    test('the swap/layout-switch buttons track wherever the divider '
        'actually is, not a fixed screen center', () {
      final start = source.indexOf(
        'Align(\n            // Reported 2026-09-11',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 900);
      expect(
        body.contains(
          '(swapped ? builderFlex / 1000 : architectFlex / 1000) * 2 - 1,',
        ),
        isTrue,
        reason:
            'must be a computed Alignment.x, not the literal Alignment.center '
            'it used to be',
      );
      expect(body.contains('Alignment.center'), isFalse);
    });

    // 2026-09-11: "when i widen the chat boxes on relay, and then close
    // crews, and then reopen crews, it collapses the chat boxes instead of
    // leaving them at the desired size." The persist-on-release call is
    // fire-and-forget (unawaited) at the drag site -- a natural
    // drag-then-immediately-close sequence could quit before that network
    // write ever reached the bridge. Fixed at the one place that's
    // guaranteed to be awaited before the app actually exits.
    test('a pending split-fraction save is awaited before the app is '
        'allowed to actually exit', () {
      final start = source.indexOf(
        'Future<AppExitResponse> _onExitRequested()',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 900);
      final guardIndex = body.indexOf('if (_relaySplitDragOverride != null) {');
      final stashIndex = body.indexOf(
        '_stashDraftFor(_activeSessionId, persistNow: true);',
      );
      expect(guardIndex, greaterThan(-1));
      expect(stashIndex, greaterThan(-1));
      expect(
        guardIndex < stashIndex,
        isTrue,
        reason:
            'must be checked at the very top, before anything else '
            'in the exit sequence can return early',
      );
      final guardBody = body.substring(guardIndex, stashIndex);
      expect(guardBody.contains('await _onRelaySplitDragEnd();'), isTrue);
    });

    test('the side-by-side view actually receives the fraction and both '
        'drag callbacks, not just the widget class declaring them', () {
      final start = source.indexOf('splitFraction: _relaySplitFraction,');
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 150);
      expect(
        body.contains('onSplitDragUpdate: _onRelaySplitDragUpdate,'),
        isTrue,
      );
      expect(body.contains('onSplitDragEnd:'), isTrue);
    });
  });
}

void _relayOuterChatWidthTests() {
  // 2026-09-11: "this is how wide they should be... I want them to stay
  // as wide as possible." The INNER Architect/Builder divider was never
  // the real ceiling -- the OUTER chat-vs-viewer split (a separate,
  // pre-existing resize) was still using the ordinary solo-chat default,
  // capped at 520px total, even with a relay pair showing two panes in it.
  group('the outer chat-vs-viewer width defaults wide for Relay '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('relay gets its own default, computed from whether a chat '
        'override (a relay pair) is actually showing', () {
      final start = source.indexOf(
        'final isRelayActive = widget.chatOverride != null;',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 700);
      expect(body.contains('final defaultChatWidth = isRelayActive'), isTrue);
      expect(
        body.contains('? maxChatWidth\n            : soloDefaultChatWidth;') ||
            body.contains('? maxChatWidth : soloDefaultChatWidth;'),
        isTrue,
        reason:
            'relay must default to the WIDEST this split allows, not '
            'the narrow solo-chat starting point',
      );
    });
  });
}

void _closeLastTabClearsProjectTests() {
  // 2026-09-12: "all tabs closed but project remained." _selectedProjectRootState
  // is a separate field from _activeSessionId, never derived from it, so
  // closing the very last tab left it naming the last project -- the
  // project pane stayed lit and expanded over an app with no chat open
  // anywhere, instead of the genuinely empty state closing every tab
  // should land on.
  group('closing the last open tab also clears the selected project '
      '(source-shape)', () {
    final source = File('lib/main.dart').readAsStringSync();

    test('the reset is scoped to the "nothing left open" case, not every '
        'tab close', () {
      final start = source.indexOf('void _closeSessionTab(String sessionId)');
      final body = source.substring(start, start + 2200);
      final nextIdNullIndex = body.indexOf('if (nextId == null) {');
      final resetIndex = body.indexOf("_selectedProjectRootState = '';");
      expect(nextIdNullIndex, greaterThan(-1));
      expect(resetIndex, greaterThan(-1));
      expect(
        nextIdNullIndex < resetIndex,
        isTrue,
        reason:
            'must only clear the project when there truly is no tab '
            'left to fall back to',
      );
    });
  });
}

void _defaultTargetTests() {
  group('defaultRelayTarget', () {
    test('an explicit hint in the message wins over everything else', () {
      final source = _relaySession(id: 'claude-1', agent: 'claude');
      const message = CrewsMessage(
        id: 'm',
        role: 'assistant',
        agent: 'claude',
        content: 'Tell Codex this: do the thing.',
      );
      final targets = [
        _relaySession(id: 'codex-1', agent: 'codex'),
        _relaySession(id: 'gemini-1', agent: 'gemini'),
      ];
      expect(defaultRelayTarget(source, message, targets).id, 'codex-1');
    });

    test('a deliberate Relay pairing wins over the opposite-agent guess', () {
      // The reported case: Claude's paired Builder happens to be a SECOND
      // Claude chat, not Codex -- the old opposite-agent guess would have
      // picked the wrong one.
      final source = _relaySession(
        id: 'claude-architect',
        agent: 'claude',
        relayPartnerSessionId: 'claude-builder',
      );
      const message = CrewsMessage(
        id: 'm',
        role: 'assistant',
        agent: 'claude',
        content: 'No hint here.',
      );
      final targets = [
        _relaySession(id: 'codex-1', agent: 'codex'),
        _relaySession(id: 'claude-builder', agent: 'claude'),
      ];
      expect(defaultRelayTarget(source, message, targets).id, 'claude-builder');
    });

    test('with no hint and no pairing, falls back to the opposite agent', () {
      final source = _relaySession(id: 'claude-1', agent: 'claude');
      const message = CrewsMessage(
        id: 'm',
        role: 'assistant',
        agent: 'claude',
        content: 'No hint here.',
      );
      final targets = [
        _relaySession(id: 'gemini-1', agent: 'gemini'),
        _relaySession(id: 'codex-1', agent: 'codex'),
      ];
      expect(defaultRelayTarget(source, message, targets).id, 'codex-1');
    });

    test('a pairing pointed at a tab that is not actually open falls '
        'through to the next rule instead of crashing', () {
      final source = _relaySession(
        id: 'claude-1',
        agent: 'claude',
        relayPartnerSessionId: 'closed-tab',
      );
      const message = CrewsMessage(
        id: 'm',
        role: 'assistant',
        agent: 'claude',
        content: 'No hint here.',
      );
      final targets = [_relaySession(id: 'codex-1', agent: 'codex')];
      expect(defaultRelayTarget(source, message, targets).id, 'codex-1');
    });
  });
}

void _projectChatSidePersistenceTests() {
  group('projectChatSideFromPreferences', () {
    // "currently it defaults to chat on left, but I always end up
    // switching it back to right."
    test('an explicit saved "left" is honoured', () {
      expect(
        projectChatSideFromPreferences({'project_chat_side': 'left'}),
        'left',
      );
    });

    test('an explicit saved "right" is honoured', () {
      expect(
        projectChatSideFromPreferences({'project_chat_side': 'right'}),
        'right',
      );
    });

    test('nothing saved yet defaults to right, the existing behaviour', () {
      expect(projectChatSideFromPreferences({}), 'right');
    });

    test('a garbage value never crashes, falls back to right', () {
      expect(
        projectChatSideFromPreferences({'project_chat_side': 'sideways'}),
        'right',
      );
    });
  });

  group('relaySendModeFromPreferences', () {
    // Asked for 2026-09-10: a standing setting, not a per-turn choice --
    // "this option shouldn't appear on every turn, it should be in the
    // relay options section... in settings."
    test('an explicit saved "auto" is honoured', () {
      expect(relaySendModeFromPreferences({'relay_send_mode': 'auto'}), 'auto');
    });

    test('an explicit saved "confirm" is honoured', () {
      expect(
        relaySendModeFromPreferences({'relay_send_mode': 'confirm'}),
        'confirm',
      );
    });

    test('nothing saved yet defaults to confirm, the safer choice', () {
      expect(relaySendModeFromPreferences({}), 'confirm');
    });

    test('a garbage value never crashes, falls back to confirm', () {
      expect(
        relaySendModeFromPreferences({'relay_send_mode': 'whenever'}),
        'confirm',
      );
    });
  });

  group(
    'the Relay setting lives under Projects in Settings (source-shape)',
    () {
      final source = File('lib/main.dart').readAsStringSync();

      test('a Projects tab exists in the options dialog', () {
        final start = source.indexOf('static const _tabs = [');
        final body = source.substring(start, start + 500);
        expect(body.contains("_OptionsTabSpec('projects', 'Projects'"), isTrue);
      });

      test('its panel offers the send-mode choice, not a per-turn prompt', () {
        final start = source.indexOf('Widget _projectsPanel()');
        final body = source.substring(start, start + 1300);
        expect(body.contains("title: 'Relay'"), isTrue);
        expect(body.contains('_relaySendMode'), isTrue);
        expect(body.contains("'confirm': 'Copy, then I send'"), isTrue);
        expect(body.contains("'auto': 'Send immediately'"), isTrue);
        // 2026-09-11, final design: "confirm mode and auto are similar,
        // it's just one of them lets you edit a message before it
        // commits, and the other auto commits the message." Both need
        // the same button press -- neither mode may claim to act on its
        // own.
        expect(
          body.contains('Both need the same tap on the finished reply'),
          isTrue,
        );
      });

      test('saving Options actually persists relay_send_mode', () {
        final start = source.indexOf('Future<void> _save() async {');
        final body = source.substring(start, start + 1700);
        expect(body.contains("'relay_send_mode': _relaySendMode"), isTrue);
      });
    },
  );

  group('bringing both sides up to speed with a shared handoff '
      '(source-shape)', () {
    // First built as one more field on the main setup screen; rejected on
    // sight: "not a fan of this... this 'bring both up to speed(optional)'
    // is a horrble way to say it, and shouldn't exist on this page. it
    // should be 'Acquire Hand Off' then the drop down... id prefer we
    // start the architect and builder process first, and the NEXT screen
    // asks if we want Acquire a hand off." Rebuilt as its own dialog,
    // asked only after Architect and Builder are both settled.
    final source = File('lib/main.dart').readAsStringSync();

    test('the main setup screen no longer carries a handoff field at all', () {
      final typedefStart = source.indexOf('typedef RelayModeChoice = ({');
      final typedefEnd = source.indexOf('});', typedefStart);
      final body = source.substring(typedefStart, typedefEnd);
      expect(body.contains('handoff'), isFalse);
      expect(source.contains("'Bring both up to speed"), isFalse);
    });

    test('the handoff prompt is its own dialog, titled the way he asked', () {
      final start = source.indexOf('Future<String?> _promptRelayHandoffSource');
      final body = source.substring(start, start + 2000);
      expect(body.contains("Text('Acquire Hand Off?')"), isTrue);
      expect(body.contains("Text('Acquire Hand Off')"), isTrue);
      expect(body.contains("Text('Skip')"), isTrue);
    });

    test('it is skipped entirely -- no dialog at all -- when there is no '
        'existing chat on this project to pull from', () {
      final start = source.indexOf('Future<String?> _promptRelayHandoffSource');
      final body = source.substring(start, start + 300);
      expect(body.contains('if (candidates.isEmpty'), isTrue);
    });

    test('the candidates it is shown are filtered through '
        'handoffSourceCandidates first -- leftover relay chats never reach '
        'the picker', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 4600);
      expect(
        body.contains(
          '_promptRelayHandoffSource(\n      handoffSourceCandidates(candidates),\n    );',
        ),
        isTrue,
      );
    });

    test('it is asked AFTER Architect and Builder are resolved and paired, '
        'not on the same screen as picking them', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 4600);
      final pairCall = body.indexOf('_bridge.pairRelay(');
      final promptCall = body.indexOf('_promptRelayHandoffSource(');
      expect(pairCall, greaterThan(-1));
      expect(promptCall, greaterThan(-1));
      expect(pairCall < promptCall, isTrue);
    });

    test('a chosen source is staged into BOTH the Architect and the '
        'Builder, not just one', () {
      final start = source.indexOf('Future<void> _deployRelayHandoffs');
      final end = source.indexOf(
        '}\n\n',
        source.indexOf('await deployTo(architectId', start),
      );
      final body = source.substring(start, end + 1);
      expect(body.contains('deployTo(architectId'), isTrue);
      expect(body.contains('deployTo(builderId'), isTrue);
      expect(
        body.contains('_bridge.deployHandoffToExisting('),
        isTrue,
        reason:
            'reuses the existing single-target handoff endpoint, not a '
            'new summarizer',
      );
    });

    test('handing a chat off to itself is skipped rather than sent to the '
        'bridge to fail', () {
      final start = source.indexOf('Future<void> _deployRelayHandoffs');
      final body = source.substring(start, start + 900);
      expect(body.contains('if (targetId == sourceId) return null;'), isTrue);
    });

    test('a staged target that happens to be the active session updates '
        '_messages directly, not just the cache', () {
      // Reported: "I pressed acquire hand off, but nothing happened that I
      // can see." Root cause: _messagesForSession reads _messages, not
      // _sessionContentCache, for whichever session is _activeSessionId --
      // writing only the cache silently did nothing for that one side.
      final start = source.indexOf('Future<void> _deployRelayHandoffs');
      final body = source.substring(start, start + 2000);
      expect(body.contains('if (_activeSessionId == targetId) {'), isTrue);
      expect(
        body.contains('_messages = _sanitizeMessages(targetId, messages);'),
        isTrue,
      );
    });

    test('is only invoked when a source was actually chosen (Skip returns '
        'nothing)', () {
      final start = source.indexOf('Future<void> _openRelayModeDialog');
      final body = source.substring(start, start + 4600);
      expect(
        body.contains('handoffSourceId != null && handoffSourceId.isNotEmpty'),
        isTrue,
      );
      expect(body.contains('_deployRelayHandoffs('), isTrue);
    });
  });

  group('Relay\'s two composers are fully independent (source-shape)', () {
    // Reported 2026-09-10: "I still need to be able to chat to both of
    // them, my chat shouldn't be going to the other chat box. So if I chat
    // to architect, its response is what I need to send. So how do we work
    // this out? do I have two sets of send buttons?" Root cause: every
    // composer in the app -- including, until now, Relay's two -- shares
    // ONE _promptController that switches target when a different session
    // is "activated" (contract §5/C-04). Right for one thing at a time,
    // wrong for Relay, where both sides are meant to be worked at once.
    final source = File('lib/main.dart').readAsStringSync();

    test('each relay session gets its own permanent controller and focus '
        'node, not the single shared one', () {
      final start = source.indexOf(
        'TextEditingController _relayControllerFor(',
      );
      final end = source.indexOf('FocusNode _relayFocusNodeFor(');
      expect(start, greaterThan(-1));
      expect(end, greaterThan(start));
      final body = source.substring(start, end);
      expect(body.contains('_relayComposerControllers.putIfAbsent('), isTrue);
    });

    test('the architect and builder composers are built from that, not '
        'from the shared composerWithUsageStripFor', () {
      final start = source.indexOf('architectComposer: _relayComposerFor(');
      final altStart = source.indexOf(
        'architectComposer: composerWithUsageStripFor(',
      );
      expect(start, greaterThan(-1));
      expect(altStart, equals(-1));
      final builderStart = source.indexOf(
        'builderComposer: _relayComposerFor(',
      );
      expect(builderStart, greaterThan(-1));
    });

    test('a relay composer is always usable, never gated on '
        '_activeSessionId the way split view deliberately still is', () {
      final start = source.indexOf('Widget _relayComposerFor(');
      final end = source.indexOf('Future<void> _deployRelayHandoffs');
      final body = source.substring(start, end);
      expect(body.contains('selected: true,'), isTrue);
    });

    test('sending from one relay composer calls the session-explicit send, '
        'never the shared _sendPrompt', () {
      final start = source.indexOf('Future<void> _sendRelayPrompt(');
      final end = source.indexOf('Future<void> _interruptAndSendRelayPrompt(');
      final body = source.substring(start, end);
      expect(
        body.contains('_sendPromptToSession(session: session, text: text)'),
        isTrue,
      );
      expect(body.contains('_promptController'), isFalse);
      expect(body.contains('_activeSessionId'), isFalse);
    });

    test('stop, interrupt-and-send, and the queue button all target that '
        'session explicitly too, not whichever chat is merely active', () {
      final start = source.indexOf('Widget _relayComposerFor(');
      final end = source.indexOf('Future<void> _deployRelayHandoffs');
      final body = source.substring(start, end);
      expect(
        body.contains('onStop: () => _stopSessionTurn(session.id)'),
        isTrue,
      );
      expect(
        body.contains(
          'onInterruptAndSend: () => _interruptAndSendRelayPrompt(session)',
        ),
        isTrue,
      );
      expect(
        body.contains('onQueue: () => _openQueueDialogFor(session.id)'),
        isTrue,
      );
    });

    test('the controllers and focus nodes are disposed with the rest of '
        'the state, not leaked', () {
      final start = source.indexOf('void dispose() {');
      final body = source.substring(start, start + 1600);
      expect(body.contains('_relayComposerControllers.values'), isTrue);
      expect(body.contains('_relayComposerFocusNodes.values'), isTrue);
    });
  });

  group('setting up two new relay chats no longer flickers through them '
      '(source-shape)', () {
    // Reported 2026-09-10: "after I select architect and builder before
    // hand off screen menu, it windows flicker." Each new chat used to
    // navigate the WHOLE app there as it was created -- once for
    // Architect, again for Builder -- before the merged relay view even
    // existed to land on.
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('Future<String?> _resolveRelayParticipant');
    final end = source.indexOf(
      '/// One role\'s half of Relay setup',
      start + 1,
    );
    final body = source.substring(start, end == -1 ? start + 2000 : end);

    test(
      'a new participant is merged into state quietly, not navigated to',
      () {
        expect(body.contains('await _applyProjectOpenResult('), isFalse);
        expect(body.contains('_sessions = [\n          created,'), isTrue);
      },
    );
  });

  group('acquiring a hand off actually starts the Architect '
      '(source-shape)', () {
    // Reported 2026-09-10: "after clicking acquire hand off, theres no
    // indication of a hand off being made, nothing that happens... it
    // needs to send the first chat to architect." Staging alone is
    // silent; a real turn is the only thing that visibly happens.
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('Future<void> _deployRelayHandoffs');
    final end = source.indexOf(
      '/// The other half of "it needs to send the first chat',
    );
    final body = source.substring(start, end);

    test('the architect target is captured so it can be started', () {
      expect(
        body.contains('final architect = await deployTo(architectId'),
        isTrue,
      );
    });

    test('a real message is sent to the Architect once staging succeeds, '
        'without blocking the rest of setup on the whole turn finishing', () {
      // Reported 2026-09-10: "there was no sign of an actual hand off."
      // Root cause: this used to be awaited, so the entire Architect turn
      // (41+ seconds, watched live) had to finish before the setup flow's
      // final _selectProjectRoot ever ran -- nothing on screen changed for
      // that whole window. Firing it and moving on is the actual fix.
      expect(body.contains('unawaited('), isTrue);
      expect(body.contains('_sendPromptToSession('), isTrue);
      expect(body.contains('session: architect'), isTrue);
      expect(
        body.contains(
          'await _sendPromptToSession(session: architect, text: \'Begin.\');',
        ),
        isFalse,
        reason: 'must not be awaited -- that is the exact bug reported',
      );
    });

    test('the Builder never gets an unprompted kickoff -- it still waits '
        'for the Architect\'s first Start N', () {
      expect(body.contains('await deployTo(builderId'), isTrue);
      expect(body.contains('_sendPromptToSession(session: builder'), isFalse);
    });
  });

  group('forwarding a finished relay reply to the partner (source-shape)', () {
    // The other half of "it needs to send the first chat to architect
    // which allows you to send architect's chat to the builder" -- once
    // Architect's own turn actually finishes with a real Start/Complete
    // block, this is what makes it reach the Builder.
    final source = File('lib/main.dart').readAsStringSync();

    test('a candidate is only real once the turn actually finished, '
        'parsed as Relay shape, and was not already handled', () {
      final start = source.indexOf(
        '({ParsedRelayReply parsed, String key, String messageId})?',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 1400);
      expect(
        body.contains('if (_isSessionBusy(session.id)) return null;'),
        isTrue,
      );
      expect(body.contains('parseRelayReply(latest.content, role)'), isTrue);
      // 2026-09-11: "still no send button" -- a SECOND real reply that
      // happened to open with the same Start N as an earlier one (the
      // numbering had stalled there) hit the same kind+number key the
      // first one left marked forwarded, and was silently treated as a
      // duplicate of it forever. The message's own id is unique per
      // reply; the number on the label is not.
      expect(
        body.contains("final key = '\${session.id}:\${latest.id}';"),
        isTrue,
        reason:
            'must key off the message itself, not the Start/Complete '
            'number, which can legitimately repeat',
      );
      expect(body.contains('_relayForwardedKeys.contains(key)'), isTrue);
      expect(
        body.contains('session.relayLastForwardedKey == key'),
        isTrue,
        reason:
            'the in-memory set alone is not restart-proof -- the disk-'
            'persisted field must gate the candidate too',
      );
    });

    // 2026-09-11, final design: "confirm mode and auto are similar, it's
    // just one of them lets you edit a message before it commits, and the
    // other auto commits the message. This way at the end of every turn
    // you still have the opportunity to send a message of your own." Both
    // modes now require the SAME button press; only what that press does
    // differs, so there is always a human action at the end of a turn.
    test('auto mode\'s button press sends immediately, past the composer', () {
      final start = source.indexOf('Future<void> _sendRelayForwardNow({');
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 900);
      // BUILD 52 correction: dispatches through the transport's ONE
      // prepared-handoff operation (deliverPreparedHandoff), which sends
      // via RelaySendPort/_SessionSendPort internally -- same real
      // dispatch, now via the shared seam every path uses.
      expect(body.contains('transport.deliverPreparedHandoff('), isTrue);
      expect(
        body.contains('_relayControllerFor(to.id).text ='),
        isFalse,
        reason:
            "auto mode's send-now path must never touch the target "
            'composer -- it dispatches directly',
      );
    });

    test('confirm mode drops it into the partner\'s OWN composer, '
        'focused -- never a blind send', () {
      final start = source.indexOf('void _stageRelayForward(');
      final end = source.indexOf('Future<void> _sendRelayForwardNow({');
      expect(end, greaterThan(start));
      final body = source.substring(start, end);
      expect(
        body.contains(
          '_relayControllerFor(to.id).text = relayForwardComposerText(',
        ),
        isTrue,
      );
      expect(
        body.contains('_relayFocusNodeFor(to.id).requestFocus();'),
        isTrue,
      );
      expect(body.contains('_sendPromptToSession'), isFalse);
    });

    test('the same key both gates auto-sending and the manual bar, so '
        'neither ever offers or sends the same reply twice', () {
      expect(
        source.contains('final _relayForwardedKeys = <String>{};'),
        isTrue,
      );
    });

    // Reported 2026-09-11: "after auto copy to other chat and pressing
    // send, the message disappears." Root cause: a finished turn whose
    // session id isn't `_activeSessionId` gets its local transcript
    // cache evicted, on the assumption the turn finished on a tab you
    // switched away from. A relay composer's session is NEVER
    // `_activeSessionId` by design -- so every relay send tripped this,
    // wiping the transcript for a pane still on screen the whole time.
    test('a visible relay half is exempt from the "you switched tabs" '
        'cache eviction -- it is on screen, not a background tab', () {
      final start = source.indexOf(
        'final visiblePair = _activeProjectRelayPair;',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 700);
      expect(
        body.contains(
          'routingSessionId == visiblePair.\$1.id ||\n'
          '              routingSessionId == visiblePair.\$2.id',
        ),
        isTrue,
      );
      expect(
        body.contains(
          'if (routingSessionId != _activeSessionId && !isVisibleRelayHalf) {',
        ),
        isTrue,
      );
      expect(
        body.contains('_sessionContentCache.remove(routingSessionId);'),
        isTrue,
      );
    });
  });

  group('pairing closes other tabs already open for the same project '
      '(source-shape)', () {
    // Reported 2026-09-10, from a screenshot showing two tabs open at once
    // for one project right after pairing: "when doing a relay project tab
    // it can exist among other project tabs, but not open more than one
    // tab. im not exactly sure why two tabs are open here... it should
    // never have highlighted the tab that wasn't the split tab." Repeated
    // testing (or an old pre-Relay split-view pair) left extra tabs open
    // for the SAME project; pairing now closes every one of them except
    // the pair it just made.
    final source = File('lib/main.dart').readAsStringSync();
    final start = source.indexOf('Future<void> _openRelayModeDialog');
    final end = source.indexOf(
      '/// Reported 2026-09-10, right after finding Relay Mode required',
    );
    final body = source.substring(start, end == -1 ? start + 4000 : end);

    test('every open tab belonging to this project, other than the pair '
        'just made, is dropped', () {
      expect(
        body.contains('if (id == architectId || id == builderId) return true;'),
        isTrue,
      );
      expect(
        body.contains('projectChatRootForSession(other.first) != root'),
        isTrue,
      );
    });

    test('a stale split-view pair pointing at a now-closed tab is cleaned '
        'up, not left dangling', () {
      expect(
        body.contains(
          '_pruneSplitStateFor(openIds: _openTabIds, sessions: _sessions);',
        ),
        isTrue,
      );
    });

    test('other projects\' tabs (and non-project tabs) are never touched '
        '-- only THIS project\'s', () {
      expect(
        body.contains('final other = _sessions.where((s) => s.id == id);'),
        isTrue,
      );
      expect(body.contains('if (other.isEmpty) return true;'), isTrue);
    });
  });

  group('every tab can be closed, including the last one (source-shape)', () {
    // Reported 2026-09-10: "Let's also make it so that ALL tabs are able
    // to be closed both in conversations and in projects to avoid
    // confusion." The close button used to hide itself on the only
    // remaining tab (canCloseTabs = tabs.length > 1), and _closeSessionTab
    // itself refused outright below that same threshold -- both had to
    // go, or the button would appear but silently do nothing.
    final source = File('lib/main.dart').readAsStringSync();

    test('_closeSessionTab no longer refuses when it is the only tab left', () {
      final start = source.indexOf('void _closeSessionTab(String sessionId)');
      final body = source.substring(start, start + 300);
      expect(
        body.contains('_openTabIds.length <= 1'),
        isFalse,
        reason: 'the only-tab-left refusal must be gone entirely',
      );
    });

    test('closing the last tab reaches a real, handled empty state -- no '
        'null passed on to the routing/loading calls that require one', () {
      final start = source.indexOf('void _closeSessionTab(String sessionId)');
      final end = source.indexOf('Future<void> _answerLiveQuestion(');
      final body = source.substring(start, end);
      expect(body.contains('if (nextId == null) return;'), isTrue);
    });

    test('the top bar never hides the close button for a lone tab '
        'anymore', () {
      expect(source.contains('final canCloseTabs = tabs.length > 1;'), isFalse);
    });
  });

  group('a pending forward is visible even off the current project '
      '(source-shape)', () {
    // Reported 2026-09-10: "nothing tells you a forward is waiting."
    // Confirm mode's forward bar only ever showed on the project
    // currently open in the project view -- switching away hid the fact
    // entirely, with nothing on the tab itself to say work was sitting
    // there. Checked for every open relay pair, not just the current one.
    final source = File('lib/main.dart').readAsStringSync();

    test('computed for every relay session across ALL open tabs, not just '
        'the project currently on screen', () {
      final start = source.indexOf(
        'final relayForwardPendingSessionIds = <String>{};',
      );
      final body = source.substring(start, start + 500);
      expect(body.contains('for (final session in _sessions) {'), isTrue);
      expect(
        body.contains('_relayForwardCandidate(session, session.relayRole)'),
        isTrue,
      );
    });

    test('never computed at all in auto mode -- nothing is ever left '
        'pending there to flag', () {
      final start = source.indexOf(
        'final relayForwardPendingSessionIds = <String>{};',
      );
      final body = source.substring(start, start + 300);
      expect(
        body.contains(
          "relaySendModeFromPreferences(_displayPreferences) != 'auto'",
        ),
        isTrue,
      );
    });

    test('the merged tile checks BOTH halves of the pair, since either '
        'side could be the one holding it', () {
      final start = source.indexOf('hasPendingForward:');
      final body = source.substring(start, start + 320);
      expect(
        body.contains(
          'relayForwardPendingSessionIds.contains(\n                                session.id,',
        ),
        isTrue,
      );
      expect(
        body.contains(
          'relayForwardPendingSessionIds.contains(\n                                relayPartner.id,',
        ),
        isTrue,
      );
    });

    test('RelayWorkspaceTab actually renders a visible marker for it', () {
      final start = source.indexOf('class RelayWorkspaceTab');
      final end = source.indexOf('class _SplitWorkspaceTabConnector');
      final body = source.substring(start, end);
      expect(body.contains('if (hasPendingForward) ...['), isTrue);
      expect(body.contains('Icons.arrow_forward'), isTrue);
    });
  });

  group('Relay\'s message panel got its room back (source-shape)', () {
    // Reported 2026-09-10 across three rounds the same evening: (1) "the
    // main culprit is that theres very little text box room" -- model/
    // effort moved to the header, the forward button moved off the
    // composer entirely, side padding shrank; (2) "chats themselves now
    // need to be centered and text boxes widened"; (3) "the tokens and
    // tools section... no longer need to be there in relay mode" and "we
    // need a button inside the chat bubble that sends it... both send
    // button on the chat now belong just to the user." All four scoped to
    // Relay only -- the ordinary single-chat composer/conversation are
    // untouched throughout.
    final source = File('lib/main.dart').readAsStringSync();

    test('the composer can hide its own model/effort row entirely, and '
        'moves hand-off/stop/send inline with the text field instead of '
        'their own control line beneath it', () {
      final start = source.indexOf('class _Composer extends StatelessWidget');
      final body = source.substring(start, start + 27000);
      expect(body.contains('final bool showModelEffortRow;'), isTrue);
      // Reported 2026-09-10, a later round: "move the send arrow up above
      // the line. we can remove the line entirely in this relay mode."
      // Hand-off/stop/send render inline beside the queue button when
      // there's no model/effort row -- the divider + old control line
      // only render at all when showModelEffortRow is true.
      expect(body.contains('if (!showModelEffortRow) ...['), isTrue);
      expect(body.contains('composerActionButtons(),'), isTrue);
      expect(body.contains('if (showModelEffortRow) ...['), isTrue);
      // The forward button lived here for two rounds (a bar, then an
      // icon) before moving to the bubble -- neither trace should remain.
      expect(body.contains('leadingControl'), isFalse);
    });

    test('Relay\'s own composer builder turns the model/effort row off '
        'by default, and only brings the usage strip back for the side-'
        'by-side layout that asks for it', () {
      final start = source.indexOf('Widget _relayComposerFor(');
      final end = source.indexOf('Widget _relayHeaderModelControlsFor(');
      final body = source.substring(start, end);
      expect(body.contains('bool compact = true,'), isTrue);
      expect(body.contains('showModelEffortRow: !compact,'), isTrue);
      // Reported 2026-09-10: "the tokens and tools section under the send
      // chat box no longer need to be there in relay mode... they are
      // repeated right under the chat itself." The finished bubble's own
      // footer already carries this -- the compact (stacked) composer
      // never shows the strip, only side by side's `compact: false` does.
      // BUILD 59: `composer` became `body` when locked composers gained a
      // one-line lock explanation above the composer itself, in BOTH
      // layouts -- the exact thing this assertion (compact never shows
      // the strip) still holds regardless of that wrapper's name.
      expect(body.contains('if (compact) return body;'), isTrue);
    });

    test('the old full-width forward bar and its icon-button successor '
        'are both gone outright, not just renamed', () {
      expect(source.contains('class _RelayForwardBar'), isFalse);
      expect(source.contains('class _RelayForwardButton'), isFalse);
      expect(source.contains('architectForwardBar'), isFalse);
      expect(source.contains('builderForwardBar'), isFalse);
    });

    test('the forward control carries a message id too now -- the button '
        'moved back INTO the bubble, so it needs to target one specific '
        'reply, not the pane at large', () {
      final start = source.indexOf(
        '({String messageId, String otherRoleLabel, VoidCallback onForward})?',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 1700);
      expect(body.contains('_relayForwardControlFor({'), isTrue);
      expect(
        body.contains(
          'final candidate = _relayForwardCandidate(from, fromRole);',
        ),
        isTrue,
      );
      expect(body.contains('messageId: candidate.messageId,'), isTrue);
      // 2026-09-11: onForward branches by mode now (send immediately vs.
      // stage for review) instead of always calling _stageRelayForward
      // directly -- both call sites still live right here either way.
      expect(body.contains('_sendRelayForwardNow('), isTrue);
      expect(body.contains('_stageRelayForward('), isTrue);
    });

    // Reported 2026-09-11, reversing the prior round's corner FAB: "you
    // incorrectly moved the send to architect WAY outside the chat
    // bubble it needs to exist INSIDE THE CHAT BUBBLE to the lower right
    // under the words, and not be that big." Back on the message bubble
    // itself, same size as the existing copy/relay hover icons.
    test('the forward button lives in the bubble\'s own hover-actions '
        'row, sized like its copy/relay neighbours -- not a pane-corner '
        'FAB', () {
      final relayKeyStart = source.indexOf(
        "key: const ValueKey('agent-bubble-relay')",
      );
      expect(relayKeyStart, greaterThan(-1));
      final start = relayKeyStart - 1800; // back up to the row wrapping it
      final body = source.substring(start, relayKeyStart + 2900);
      expect(body.contains('if (widget.onForward != null)'), isTrue);
      expect(body.contains("'agent-bubble-forward'"), isTrue);
      expect(
        body.contains("'Send to \${widget.forwardOtherRoleLabel}'"),
        isTrue,
      );
      expect(body.contains('onPressed: widget.onForward,'), isTrue);
      expect(body.contains('widget.forwardIcon,'), isTrue);
      // Reported the same round: "it needs to look like the send button
      // looks in the main chat place" -- IconButton.filled, same accent
      // fill/white icon as the ordinary composer's send button, just
      // small enough for the hover row.
      expect(body.contains('IconButton.filled('), isTrue);
      expect(body.contains('backgroundColor: _accent,'), isTrue);
      expect(body.contains('foregroundColor: Colors.white,'), isTrue);
      // Reported the same round: "that arrow belongs to the right... it
      // needs to exist... to the lower right." Right-aligned within the
      // hover row via spaceBetween, not inline with copy/relay on the left.
      expect(
        body.contains('mainAxisAlignment: MainAxisAlignment.spaceBetween,'),
        isTrue,
      );
    });

    test('_RelayForwardFab is gone entirely -- the pane-corner design was '
        'fully reverted, not left dead alongside the bubble button', () {
      expect(source.contains('_RelayForwardFab'), isFalse);
      expect(source.contains('architectForwardFab'), isFalse);
      expect(source.contains('builderForwardFab'), isFalse);
    });

    test('each role\'s forward icon is computed by relayForwardIcon, not a '
        'fixed constant -- layout and swap can both move where the '
        'partner actually renders', () {
      final architectStart = source.indexOf(
        'final architectForwardIcon = relayForwardIcon(',
      );
      expect(architectStart, greaterThan(-1));
      final architectBody = source.substring(
        architectStart,
        architectStart + 200,
      );
      expect(architectBody.contains("fromRole: 'architect',"), isTrue);

      final builderStart = source.indexOf(
        'final builderForwardIcon = relayForwardIcon(',
      );
      expect(builderStart, greaterThan(-1));
      final builderBody = source.substring(builderStart, builderStart + 200);
      expect(builderBody.contains("fromRole: 'builder',"), isTrue);
    });

    // Reported 2026-09-11: "when in vertical mode, the arrow that appears
    // in the chat bubble indicating it will send to architect or builder
    // must always face the one its sending to, even if it gets swapped
    // left to right, or top to bottom."
    test('relayForwardIcon: stacked, not swapped -- Architect points '
        'down (Builder is below), Builder points up', () {
      expect(
        relayForwardIcon(
          layout: 'stacked',
          swapped: false,
          fromRole: 'architect',
        ),
        Icons.arrow_downward,
      );
      expect(
        relayForwardIcon(
          layout: 'stacked',
          swapped: false,
          fromRole: 'builder',
        ),
        Icons.arrow_upward,
      );
    });

    test('relayForwardIcon: stacked, swapped -- Builder is now on top, '
        'so the icons flip', () {
      expect(
        relayForwardIcon(
          layout: 'stacked',
          swapped: true,
          fromRole: 'architect',
        ),
        Icons.arrow_upward,
      );
      expect(
        relayForwardIcon(layout: 'stacked', swapped: true, fromRole: 'builder'),
        Icons.arrow_downward,
      );
    });

    test('relayForwardIcon: side by side, not swapped -- Architect '
        'points right (Builder is to the right), Builder points left', () {
      expect(
        relayForwardIcon(
          layout: 'sideBySide',
          swapped: false,
          fromRole: 'architect',
        ),
        Icons.arrow_forward,
      );
      expect(
        relayForwardIcon(
          layout: 'sideBySide',
          swapped: false,
          fromRole: 'builder',
        ),
        Icons.arrow_back,
      );
    });

    test('relayForwardIcon: side by side, swapped -- Builder is now on '
        'the left, so the icons flip', () {
      expect(
        relayForwardIcon(
          layout: 'sideBySide',
          swapped: true,
          fromRole: 'architect',
        ),
        Icons.arrow_back,
      );
      expect(
        relayForwardIcon(
          layout: 'sideBySide',
          swapped: true,
          fromRole: 'builder',
        ),
        Icons.arrow_forward,
      );
    });

    test('the forward button is only ever offered on the ONE message '
        'that earned it -- _Conversation only passes it through when the '
        'id matches, every other bubble in the list gets none', () {
      final start = source.indexOf('message.id == forwardCandidateMessageId');
      expect(start, greaterThan(-1));
      final body = source.substring(start - 200, start + 400);
      expect(body.contains('forwardOtherRoleLabel:'), isTrue);
      expect(
        body.contains('onForward: message.id == forwardCandidateMessageId'),
        isTrue,
      );
    });

    test('model/effort now render next to the Architect/Builder label, '
        'in the header row', () {
      final start = source.indexOf(
        'class _RelayStackedChatColumn extends StatelessWidget',
      );
      final body = source.substring(start, start + 4800);
      expect(body.contains('final Widget architectHeaderControls;'), isTrue);
      expect(body.contains('final Widget builderHeaderControls;'), isTrue);
      expect(body.contains('Expanded(child: headerControls),'), isTrue);
    });

    test('the header controls are built from the exact same picker '
        'widget the composer used to show, not a new one', () {
      final start = source.indexOf(
        'Widget _relayHeaderModelControlsFor(CrewsSession session)',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 400);
      expect(body.contains('SessionModelControls('), isTrue);
    });

    test('Relay\'s two conversations use a smaller side padding than the '
        'plain single-chat view\'s fixed 26px', () {
      final start = source.indexOf('const _relayChatContentHorizontalPadding');
      expect(start, greaterThan(-1));
      final constLine = source.substring(start, start + 60);
      expect(constLine.contains('10.0'), isTrue);
      final callSiteStart = source.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final callSiteBody = source.substring(
        callSiteStart,
        callSiteStart + 7200,
      );
      final occurrences =
          'contentHorizontalPadding: _relayChatContentHorizontalPadding'
              .allMatches(callSiteBody)
              .length;
      expect(occurrences, 2); // architect's _Conversation and builder's
    });

    test('the plain single-chat conversation keeps its original fixed '
        '26px padding -- this is scoped to Relay only', () {
      final start = source.indexOf(
        'class _Conversation extends StatelessWidget',
      );
      final body = source.substring(start, start + 1200);
      expect(body.contains('this.contentHorizontalPadding = 26,'), isTrue);
    });

    test('Relay\'s bubbles opt into a much wider, centered layout instead '
        'of the ordinary chat\'s side-anchored 72%/84% cap', () {
      final start = source.indexOf('final rawMax = widget.wideAndCentered');
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 200);
      expect(body.contains('available * 0.97'), isTrue);
      expect(body.contains("available * (isUser ? 0.72 : 0.84)"), isTrue);
      final alignStart = source.indexOf('alignment: widget.wideAndCentered');
      expect(alignStart, greaterThan(-1));
      final alignBody = source.substring(alignStart, alignStart + 150);
      expect(alignBody.contains('Alignment.center'), isTrue);
    });

    test('both of Relay\'s conversations turn wideAndCentered on -- the '
        'plain single-chat conversation never sets it, so it keeps the '
        'ordinary side-anchored bubble', () {
      final callSiteStart = source.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final callSiteBody = source.substring(
        callSiteStart,
        callSiteStart + 7200,
      );
      final occurrences = 'wideAndCenteredBubbles: true'
          .allMatches(callSiteBody)
          .length;
      expect(occurrences, 2);
      final start = source.indexOf(
        'class _Conversation extends StatelessWidget',
      );
      final body = source.substring(start, start + 1300);
      expect(body.contains('this.wideAndCenteredBubbles = false,'), isTrue);
    });
  });

  group('Relay shows both agents\' usage limits, not just whichever is '
      'active (source-shape)', () {
    // Reported 2026-09-10: "in relay mode I can only see codex limit,
    // lets add claudes limit next to it." Root cause: the header's usage-
    // limits chip is keyed off _activeSessionId, which a relay composer
    // deliberately never touches -- so the OTHER role's agent was never
    // even fetched, let alone shown.
    final source = File('lib/main.dart').readAsStringSync();

    test('the secondary session is always whichever half of the pair '
        '"active" is NOT -- guaranteed to be the other agent', () {
      final start = source.indexOf(
        'final secondaryLimitsSession = relayPair == null',
      );
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 250);
      expect(
        body.contains(
          'active?.id == relayPair.\$1.id ? relayPair.\$2 : relayPair.\$1',
        ),
        isTrue,
      );
    });

    test('both agents are actually fetched, not just displayed if '
        'already cached -- fired once per build like the auto-forward '
        'check already is', () {
      final start = source.indexOf('void _maybeRefreshRelayUsageLimits(');
      expect(start, greaterThan(-1));
      final body = source.substring(start, start + 400);
      expect(body.contains('_loadUsageLimitsForSession(architect)'), isTrue);
      expect(body.contains('_loadUsageLimitsForSession(builder)'), isTrue);
      final callSite = source.indexOf(
        '_maybeRefreshRelayUsageLimits(relayPair.\$1, relayPair.\$2);',
      );
      expect(callSite, greaterThan(-1));
    });

    test('the header renders a second chip only when a secondary session '
        'exists -- null everywhere outside Relay', () {
      final start = source.indexOf('final CrewsSession? secondarySession;');
      expect(start, greaterThan(-1));
      final renderStart = source.indexOf(
        'if (secondarySession != null && showUsageLimits)',
      );
      expect(renderStart, greaterThan(-1));
      final body = source.substring(renderStart, renderStart + 400);
      expect(body.contains('_UsageLimitsChip('), isTrue);
      expect(body.contains('session: secondarySession!'), isTrue);
    });

    test('tapping the second chip opens ITS OWN session\'s dialog, not '
        'the active one', () {
      final start = source.indexOf(
        'Future<void> _showUsageLimitsDialogFor(CrewsSession? session)',
      );
      expect(start, greaterThan(-1));
      final zeroArgStart = source.indexOf(
        'Future<void> _showUsageLimitsDialog() =>',
      );
      expect(zeroArgStart, greaterThan(-1));
      final zeroArgBody = source.substring(zeroArgStart, zeroArgStart + 100);
      expect(
        zeroArgBody.contains('_showUsageLimitsDialogFor(_activeSession)'),
        isTrue,
      );
    });
  });

  group('Relay has two layouts -- stacked (default) and side by side '
      '(source-shape)', () {
    // Reported 2026-09-11: "this is really cramped... I think we could
    // also fit them side by side and keep all the same exact features as
    // the regular chat from projects. We need two modes. the one we just
    // built horizontally, which should continue to look the way we built
    // it, but then a vertical mode where the chat boxes sit side by side
    // with all the same feature locations as the original project
    // chats."
    final mainSource = File('lib/main.dart').readAsStringSync();
    final logicSource = File('lib/logic.dart').readAsStringSync();

    test('the preference defaults to stacked -- the layout everyone '
        'already has keeps working unchanged for anyone who never '
        'touches this setting', () {
      expect(
        logicSource.contains('String relayLayoutFromPreferences('),
        isTrue,
      );
      final start = logicSource.indexOf('String relayLayoutFromPreferences(');
      final body = logicSource.substring(start, start + 200);
      expect(body.contains("stored == 'sideBySide' ? 'sideBySide'"), isTrue);
      expect(body.contains(": 'stacked';"), isTrue);
    });

    test('the Settings row for it lives in the same Relay card as the '
        'send-mode setting, not a new one', () {
      final start = mainSource.indexOf("title: 'Relay',");
      final body = mainSource.substring(start, start + 2000);
      expect(body.contains("title: 'Layout',"), isTrue);
      expect(body.contains('value: _relayLayout,'), isTrue);
      expect(body.contains("'stacked': 'Stacked',"), isTrue);
      expect(body.contains("'sideBySide': 'Side by side'"), isTrue);
    });

    test('the side-by-side layout reuses _ProjectChatColumn -- the exact '
        'widget an ordinary single project chat renders, not a lighter '
        'relay-only copy', () {
      final start = mainSource.indexOf(
        'class RelaySideBySideChatColumns extends StatelessWidget',
      );
      expect(start, greaterThan(-1));
      final body = mainSource.substring(start, start + 4600);
      expect(body.contains('_ProjectChatColumn('), isTrue);
    });

    test('side by side asks the composer for compact: false -- the '
        'ordinary look, model/effort and usage strip included -- while '
        'the stacked layout keeps the compact default', () {
      final start = mainSource.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final body = mainSource.substring(start, start + 6000);
      final occurrences = 'compact: false,'.allMatches(body).length;
      expect(
        occurrences,
        2, // architect's composer and builder's, side-by-side branch only
      );
    });

    test('side by side never passes the stacked layout\'s own tight '
        'padding or wide-and-centered bubbles -- those are choices the '
        'stacked layout made for itself, not Relay-wide', () {
      final start = mainSource.indexOf(
        'class RelaySideBySideChatColumns extends StatelessWidget',
      );
      final end = mainSource.indexOf(
        'class _ProjectNoChatColumn extends StatelessWidget',
      );
      expect(end, greaterThan(start));
      final body = mainSource.substring(start, end);
      expect(body.contains('contentHorizontalPadding'), isFalse);
      expect(body.contains('wideAndCentered'), isFalse);
    });

    test('each role\'s forward icon is computed once and shared by '
        'whichever layout is active -- it is a Relay feature, not tied '
        'to one layout', () {
      final start = mainSource.indexOf(
        'final architectForwardIcon = relayForwardIcon(',
      );
      expect(start, greaterThan(-1));
      final sideBySideStart = mainSource.indexOf(
        'class RelaySideBySideChatColumns extends StatelessWidget',
      );
      final stackedStart = mainSource.indexOf(
        'class _RelayStackedChatColumn extends StatelessWidget',
      );
      expect(sideBySideStart, greaterThan(-1));
      expect(stackedStart, greaterThan(-1));
      expect(sideBySideStart, greaterThan(start));
      expect(stackedStart, greaterThan(start));
      final callSiteBody = mainSource.substring(start, start + 7000);
      final occurrences = 'forwardIcon: architectForwardIcon,'
          .allMatches(callSiteBody)
          .length;
      expect(occurrences, 2); // once per layout branch
    });

    test('side by side still labels which pane is which -- via '
        '_ProjectChatColumn\'s own titleOverride, not a separate row that '
        'would break the header seam again', () {
      final start = mainSource.indexOf(
        'class RelaySideBySideChatColumns extends StatelessWidget',
      );
      final body = mainSource.substring(start, start + 7300);
      expect(body.contains("label: 'ARCHITECT',"), isTrue);
      expect(body.contains("label: 'BUILDER',"), isTrue);
      expect(body.contains('titleOverride: Text('), isTrue);
    });

    // Reported 2026-09-11, from a screenshot: "look at the bar where it
    // says Viewer, it's overlapping the builder box." Root cause: a
    // separate 22px label row ADDED above _ProjectChatColumn broke the
    // exact-height seam every pane's header is pinned to match.
    test('_ProjectChatColumn keeps its own single 40px header row -- '
        'titleOverride replaces the label text IN it, nothing sits '
        'above it', () {
      final start = mainSource.indexOf(
        'class _ProjectChatColumn extends StatefulWidget',
      );
      final body = mainSource.substring(start, start + 500);
      expect(body.contains('this.titleOverride,'), isTrue);
      final fieldStart = mainSource.indexOf('final Widget? titleOverride;');
      expect(fieldStart, greaterThan(-1));
    });

    test('the plain single-chat column never passes titleOverride -- it '
        'keeps the ordinary "Project chat" label', () {
      // BUILD 50 correction: scoped to this ONE call site (the ordinary
      // solo project chat inside _ProjectWorkspaceView's chatBody), not
      // "wherever _ProjectChatColumn( first appears in the file" -- that
      // used to coincide with this call site by accident of file order,
      // but the crew shell's own real per-role call
      // (_crewRolePaneFor, which legitimately DOES pass titleOverride,
      // same seam as Relay's side-by-side layout) is now defined earlier
      // in the file, so a first-occurrence scan no longer finds this one.
      final start = mainSource.indexOf(
        'final chatBody =\n        widget.chatOverride ??',
      );
      expect(start, greaterThan(-1));
      final end = mainSource.indexOf(
        'class _ProjectChatColumn extends StatefulWidget',
      );
      final body = mainSource.substring(start, end);
      expect(body.contains('_ProjectChatColumn('), isTrue);
      expect(body.contains('titleOverride'), isFalse);
    });
  });

  group('a swap button flips which role renders first, in both layouts '
      '(source-shape)', () {
    // Reported 2026-09-11: "both horizontal and vertical modes need to
    // have a swap button in between them. For vertical it should be
    // right between the architect and builder titles. for horizontal it
    // should be in between the two chats off to the left."
    final mainSource = File('lib/main.dart').readAsStringSync();

    test('one shared button widget, not two different ones per layout', () {
      expect(
        mainSource.contains('class _RelaySwapButton extends StatelessWidget'),
        isTrue,
      );
    });

    // Reported 2026-09-11: "remove that horrendously huge bar in the
    // middle. not necessary for a swap button." The divider stayed its
    // original plain 4px -- the swap button floats over it via an outer
    // Stack + centered Align instead of getting dedicated layout space.
    test('stacked floats it centered over an unwidened 4px divider, '
        'using swap_vert', () {
      final start = mainSource.indexOf(
        'class _RelayStackedChatColumn extends StatelessWidget',
      );
      final body = mainSource.substring(start, start + 7000);
      expect(body.contains('final bool swapped;'), isTrue);
      expect(body.contains('final VoidCallback onSwap;'), isTrue);
      expect(
        body.contains(
          '_RelaySwapButton(icon: Icons.swap_vert, onPressed: onSwap)',
        ),
        isTrue,
      );
      expect(
        body.contains('Align(\n            alignment: Alignment.center,'),
        isTrue,
      );
      expect(
        body.contains('Container(height: 4, color: const Color(0xFF1B4352))'),
        isTrue,
      );
      expect(body.contains('? [\n                    builder,'), isTrue);
    });

    // Reported 2026-09-11, same evening he added side by side's layout
    // switch: "how do i switch back to vertical from horizontal? it's
    // not there." Stacked's own divider is wide (horizontal), unlike
    // side-by-side's narrow vertical one -- so it holds swap AND the
    // layout switch side by side, without needing to split top/center.
    test('stacked also gets a layout switch, right beside the swap '
        'button on the same wide horizontal divider', () {
      final start = mainSource.indexOf(
        'class _RelayStackedChatColumn extends StatelessWidget',
      );
      final body = mainSource.substring(start, start + 7000);
      expect(body.contains('final VoidCallback onSwitchToSideBySide;'), isTrue);
      expect(
        body.contains(
          '_RelayLayoutSwitchButton(\n'
          '                  icon: Icons.view_column_outlined,\n'
          "                  tooltip: 'Switch to side by side',\n"
          '                  onPressed: onSwitchToSideBySide,',
        ),
        isTrue,
      );
      final callSiteStart = mainSource.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final callSiteBody = mainSource.substring(
        callSiteStart,
        callSiteStart + 7700,
      );
      expect(
        callSiteBody.contains("unawaited(_persistRelayLayout('sideBySide')),"),
        isTrue,
      );
    });

    // Reported 2026-09-11, four rounds the same evening: true center alone
    // on the first ask, then "put the swap button back to where it was at
    // the top in the center. The button I wanted there is the horizontal
    // mode switch" (split them, swap at the header row), then "we might as
    // well move the swap left to right button at the top down by the
    // horizontal button" (both together, true center), then finally, once
    // the divider itself could move: "the swap buttons need to go with the
    // bar, currently they just remain in the center awkwardly" -- landed on
    // both stacked in a Column that tracks wherever the divider actually
    // is, not a fixed screen center.
    test('side by side stacks the swap button above the layout switch, '
        'both tracking the divider -- not fixed at true center', () {
      final start = mainSource.indexOf(
        'class RelaySideBySideChatColumns extends StatelessWidget',
      );
      final body = mainSource.substring(start, start + 10200);
      expect(body.contains('final bool swapped;'), isTrue);
      expect(body.contains('final VoidCallback onSwap;'), isTrue);
      expect(body.contains('final VoidCallback onSwitchToStacked;'), isTrue);
      expect(
        body.contains(
          'swapped\n                    ? [builder, divider, architect]',
        ),
        isTrue,
      );
      final alignStart = body.indexOf(
        'Align(\n            // Reported 2026-09-11',
      );
      expect(alignStart, greaterThan(-1));
      final alignBody = body.substring(alignStart, alignStart + 1150);
      final swapIndex = alignBody.indexOf(
        '_RelaySwapButton(icon: Icons.swap_horiz, onPressed: onSwap)',
      );
      final switchIndex = alignBody.indexOf(
        '_RelayLayoutSwitchButton(\n'
        '                  icon: Icons.view_agenda_outlined,\n'
        "                  tooltip: 'Switch to stacked layout',\n"
        '                  onPressed: onSwitchToStacked,',
      );
      expect(swapIndex, greaterThan(-1));
      expect(switchIndex, greaterThan(-1));
      expect(
        swapIndex < switchIndex,
        isTrue,
        reason: 'the swap sits above the layout switch in the same Column',
      );
      final buttonStart = mainSource.indexOf(
        'class _RelayLayoutSwitchButton extends StatelessWidget',
      );
      expect(buttonStart, greaterThan(-1));
      final buttonBody = mainSource.substring(buttonStart, buttonStart + 700);
      // Shared by both layouts now -- icon/tooltip come from the caller,
      // not hardcoded, since stacked needs the opposite direction.
      expect(buttonBody.contains('required this.icon,'), isTrue);
      expect(buttonBody.contains('required this.tooltip,'), isTrue);
      final callSiteStart = mainSource.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final callSiteBody = mainSource.substring(
        callSiteStart,
        callSiteStart + 3400,
      );
      expect(
        callSiteBody.contains("unawaited(_persistRelayLayout('stacked')),"),
        isTrue,
      );
    });

    test('the swap is ephemeral UI state, not a persisted preference -- '
        'a "looks better right now" toggle, unlike the layout choice', () {
      expect(mainSource.contains('var _relayRolesSwapped = false;'), isTrue);
      expect(mainSource.contains('void onRelaySwap() =>'), isTrue);
      expect(
        mainSource.contains(
          'setState(() => _relayRolesSwapped = !_relayRolesSwapped);',
        ),
        isTrue,
      );
    });

    test('the same swap flag and callback are wired into both layout '
        'branches, not duplicated', () {
      // relayForwardIcon(...) also takes a `swapped:` argument (same
      // variable, different purpose -- FAB direction, not render order),
      // so this is scoped to the two widget constructor calls only.
      final callSiteStart = mainSource.indexOf(
        'final relayChatOverride = relayPair == null',
      );
      final callSiteBody = mainSource.substring(
        callSiteStart,
        callSiteStart + 7900,
      );
      final occurrences = 'swapped: _relayRolesSwapped,'
          .allMatches(callSiteBody)
          .length;
      expect(occurrences, 2);
      final onSwapOccurrences = 'onSwap: onRelaySwap,'
          .allMatches(callSiteBody)
          .length;
      expect(onSwapOccurrences, 2);
    });
  });

  group('the layout switch is reachable from the relay view itself, not '
      'just Settings (source-shape)', () {
    // Reported 2026-09-11: "i think the button should be visible on the
    // user interface, not just in the settings menu. I saw the switch
    // should be on the tab itself."
    final mainSource = File('lib/main.dart').readAsStringSync();

    test('a toggle icon sits in the project header, null everywhere '
        'outside Relay', () {
      final start = mainSource.indexOf(
        'final VoidCallback? onOpenSecondaryUsageLimits;',
      );
      final body = mainSource.substring(start, start + 400);
      expect(body.contains('final VoidCallback? onToggleRelayLayout;'), isTrue);
      expect(body.contains('final bool relayLayoutIsSideBySide;'), isTrue);
    });

    test('pressing it writes the SAME preference key Settings does, via '
        'the same best-effort persistence pattern', () {
      final start = mainSource.indexOf(
        'Future<void> _persistRelayLayout(String layout) async {',
      );
      expect(start, greaterThan(-1));
      final body = mainSource.substring(start, start + 500);
      expect(body.contains("'relay_layout': layout"), isTrue);
    });

    test('the toggle button flips between the two layout values', () {
      final start = mainSource.indexOf(
        'onToggleRelayLayout: secondaryLimitsSession == null',
      );
      expect(start, greaterThan(-1));
      final body = mainSource.substring(start, start + 600);
      expect(body.contains("? 'stacked'"), isTrue);
      expect(body.contains(": 'sideBySide',"), isTrue);
    });
  });
}
