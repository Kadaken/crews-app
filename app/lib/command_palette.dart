// Command palette + Inspect pane — terminal-replacement plan, Phases 1 & 3.
// Kept in its own file (per the plan's collision-avoidance seam) so the
// command-surface feature grows here instead of in the 10k-line main.dart.
// Imports main.dart for shared types/colors (the same package-internal
// circular import bridge.dart already uses).
import 'package:flutter/material.dart';

import 'bridge.dart';
import 'main.dart';

/// What a palette entry does when chosen. main.dart dispatches on this so the
/// palette stays a pure picker with no app-state coupling.
enum CommandKind {
  /// New chat: POST /session/reset-context, keep the session/tab.
  resetContext,

  /// Fetch a "send directive" from an endpoint, then run it through /send.
  sendDirective,

  /// Switch to the Inspect pane.
  inspect,

  /// Change the local name the crew uses to address the owner.
  setOwnerName,

  /// Put a prepared request in the message box. Sends it straight away when
  /// the request is complete on its own; waits for the rest to be typed when
  /// it needs a subject. See kChatCommands in main.dart.
  prompt,
}

class AgentCommand {
  const AgentCommand({
    required this.id,
    required this.label,
    required this.description,
    required this.icon,
    required this.kind,
    required this.agents,
    this.directivePath = '',
    this.promptText = '',
    this.sendsImmediately = false,
    this.subjectPrompt = '',
    this.subjectHint = '',
  });

  final String id;
  final String label;
  final String description;
  final IconData icon;
  final CommandKind kind;

  /// Agents this command applies to. Empty = all agents. Bucket-(c)/(N/A)
  /// commands are simply not in this list at all — no fake buttons.
  final List<String> agents;

  /// Endpoint for CommandKind.sendDirective.
  final String directivePath;

  /// For CommandKind.prompt: the words written into the message box.
  final String promptText;

  /// For CommandKind.prompt: true when the request is complete by itself and
  /// can be sent on the spot. False when it still needs a subject, in which
  /// case [subjectPrompt] is asked for first — sending "respect " on its own
  /// would ask for a look at nothing.
  final bool sendsImmediately;

  /// What to ask for when the command needs a subject. Shown as the question
  /// above the entry box.
  ///
  /// The subject is asked for in its own small window rather than typed into
  /// the message box. Filling the message box meant overwriting whatever was
  /// already drafted there, which threw away work for the price of a mis-click.
  final String subjectPrompt;

  /// The greyed example inside the entry box.
  final String subjectHint;

  bool enabledFor(String agent) =>
      agents.isEmpty || agents.contains(agent.toLowerCase());
}

/// The live-verified command inventory, restricted to buckets (a)/(b) that
/// Crews actually implements. Slash commands with no headless equivalent
/// (/rewind, /vim, /theme, …) are deliberately absent.
const List<AgentCommand> kAgentCommands = [
  AgentCommand(
    id: 'new-chat',
    label: 'New chat (keep session)',
    description:
        'Clear the agent\'s context but keep this session and its tab.',
    icon: Icons.cleaning_services_outlined,
    kind: CommandKind.resetContext,
    agents: [],
  ),
  AgentCommand(
    id: 'compact',
    label: 'Compact context',
    description: 'Summarize the conversation in place to free context.',
    icon: Icons.compress,
    kind: CommandKind.sendDirective,
    directivePath: '/session/compact',
    // Only claude interprets /compact headlessly (plan Part 0); codex/gemini
    // would treat it as a prompt, so it is not offered for them.
    agents: ['claude'],
  ),
  AgentCommand(
    id: 'review',
    label: 'Review changes',
    description: 'Ask the agent to review the current changes.',
    icon: Icons.rate_review_outlined,
    kind: CommandKind.sendDirective,
    directivePath: '/review',
    agents: ['claude', 'codex'],
  ),
  AgentCommand(
    id: 'init',
    label: 'Init project memory file',
    description: 'Generate CLAUDE.md / AGENTS.md / GEMINI.md for this project.',
    icon: Icons.description_outlined,
    kind: CommandKind.sendDirective,
    directivePath: '/project/init',
    agents: ['claude', 'codex', 'gemini'],
  ),
  AgentCommand(
    id: 'inspect',
    label: 'Inspect (MCP · diff · doctor · hooks)',
    description: 'Read-only inspection of the agent and project.',
    icon: Icons.travel_explore_outlined,
    kind: CommandKind.inspect,
    agents: [],
  ),
  AgentCommand(
    id: 'set-owner-name',
    label: 'Set your name',
    description: 'The name Crews uses when a crew is waiting on you.',
    icon: Icons.person_outline,
    kind: CommandKind.setOwnerName,
    agents: [],
  ),
  // The shipped standard, reachable. A standard nobody can invoke is
  // decoration; these are how it gets invoked. They live here rather than as
  // their own row of buttons because the palette is already the one place
  // commands live, and two command surfaces is the duplication PQPW forbids.
  AgentCommand(
    id: 'pqpw-lite',
    label: 'PQPW Lite',
    description:
        'Audits the parts that matter most, in a few minutes. Nothing is changed. You get a numbered list and pick what to fix.',
    icon: Icons.verified_outlined,
    kind: CommandKind.prompt,
    agents: [],
    promptText: 'run PQPW lite',
    sendsImmediately: true,
  ),
  AgentCommand(
    id: 'pqpw-full',
    label: 'PQPW',
    description:
        'Audits every line, and asks whether it should be built a different way. Nothing is changed. You get a numbered list and pick what to fix. Slow, and costs more.',
    icon: Icons.travel_explore,
    kind: CommandKind.prompt,
    agents: [],
    promptText: 'run PQPW',
    sendsImmediately: true,
  ),
  AgentCommand(
    id: 'pqpw-area',
    label: 'PQPW one part',
    description:
        'Audits one part of this project in full. Type which part, then send. Nothing is changed.',
    icon: Icons.center_focus_strong_outlined,
    kind: CommandKind.prompt,
    agents: [],
    promptText: 'run PQPW ',
    subjectPrompt: 'Which part should be audited?',
    subjectHint: 'the terminal, screen share, the update button...',
  ),
  AgentCommand(
    id: 'respect',
    label: 'Respect',
    description:
        'Looks again and explains what is there. Nothing is changed. Type what to look at, then send.',
    icon: Icons.visibility_outlined,
    kind: CommandKind.prompt,
    agents: [],
    promptText: 'respect ',
    subjectPrompt: 'What should I look at?',
    subjectHint: 'the send button, why the chat jumps...',
  ),
  AgentCommand(
    id: 'log-note',
    label: 'Write it down for later',
    description:
        'Saves a note for later. Nothing happens now and the work in hand is not interrupted. Type the note, then send.',
    icon: Icons.bookmark_add_outlined,
    kind: CommandKind.prompt,
    agents: [],
    promptText: 'log: ',
    subjectPrompt: 'What should I write down?',
    subjectHint: 'the tab bar mixes projects and loose chats',
  ),
];

/// Show the `/`-style command palette filtered to [agent]. Returns the chosen
/// command, or null if dismissed.
Future<AgentCommand?> showCommandPalette(
  BuildContext context, {
  required String agent,
}) {
  final commands = kAgentCommands.where((c) => c.enabledFor(agent)).toList();
  return showDialog<AgentCommand>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) =>
        _CommandPaletteDialog(commands: commands, agent: agent),
  );
}

/// Returns the edited name, or null if the dialog is dismissed.
Future<String?> showOwnerNameDialog(
  BuildContext context, {
  required String title,
  required String initialName,
}) {
  var name = initialName;
  return showDialog<String>(
    context: context,
    builder: (context) {
      void save() => Navigator.of(context).pop(name);

      return AlertDialog(
        backgroundColor: const Color(0xFF0B1118),
        title: Text(title, style: const TextStyle(fontSize: 15)),
        content: TextFormField(
          initialValue: initialName,
          autofocus: true,
          onChanged: (value) => name = value,
          onFieldSubmitted: (_) => save(),
          decoration: const InputDecoration(
            labelText: 'Name',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: save, child: const Text('Save')),
        ],
      );
    },
  );
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({required this.commands, required this.agent});

  final List<AgentCommand> commands;
  final String agent;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.commands
        .where(
          (c) =>
              _query.isEmpty ||
              c.label.toLowerCase().contains(_query) ||
              c.description.toLowerCase().contains(_query),
        )
        .toList();
    return Dialog(
      backgroundColor: const Color(0xFF0C141F),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF27D7F2), width: 1),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(color: Color(0xFFEAF1F7), fontSize: 14),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(
                    Icons.search,
                    color: Color(0xFF8190A5),
                  ),
                  hintText: 'Command for ${_agentLabel(widget.agent)}…',
                  hintStyle: const TextStyle(color: Color(0xFF8190A5)),
                  filled: true,
                  fillColor: const Color(0xFF060B12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF263747)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF263747)),
                  ),
                ),
              ),
            ),
            Flexible(
              child: filtered.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No matching commands.',
                        style: TextStyle(color: Color(0xFF8190A5)),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final command = filtered[index];
                        return ListTile(
                          leading: Icon(
                            command.icon,
                            color: const Color(0xFF27D7F2),
                          ),
                          title: Text(
                            command.label,
                            style: const TextStyle(
                              color: Color(0xFFEAF1F7),
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            command.description,
                            style: const TextStyle(
                              color: Color(0xFF8190A5),
                              fontSize: 11.5,
                            ),
                          ),
                          onTap: () => Navigator.of(context).pop(command),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// Reported (Section N): a session with a blank/unselected assistant fell
// through to the catch-all here, was labeled "Claude", and then Inspect
// queried Claude's own MCP/doctor/hooks endpoints for an assistant that
// was never actually chosen -- the backend correctly rejected that as an
// unknown agent, and the raw HTTP failure was shown verbatim. Only a
// name this app actually recognizes may ever render as that name.
const _kKnownInspectAgents = {
  'claude',
  'codex',
  'gemini',
  'antigravity',
  'local',
  'ollama',
};

bool _isSupportedInspectAgent(String agent) =>
    _kKnownInspectAgents.contains(agent.toLowerCase());

String _agentLabel(String agent) => switch (agent.toLowerCase()) {
  'codex' => 'Codex',
  'gemini' => 'Gemini',
  'antigravity' => 'Antigravity',
  'local' || 'ollama' => 'Ollama',
  'claude' => 'Claude',
  _ => 'Assistant',
};

/// Read-only inspection pane: MCP servers, git diff, doctor, hooks for the
/// active session's agent. Terminal-replacement plan, Phase 3.
class InspectView extends StatefulWidget {
  const InspectView({
    super.key,
    required this.bridge,
    required this.session,
    this.readOnly = false,
  });

  final CrewsBridge bridge;
  final CrewsSession? session;
  // BUILD 58: defaults false, so every existing caller (the command
  // palette's own Inspect mode) is completely unchanged. When true,
  // refresh and display stay available, but the worktree review
  // section's discard/commit/merge controls can never render or
  // execute -- true even for a worker session whose worktreeBranch is
  // set, which is exactly the condition that normally shows them.
  final bool readOnly;

  @override
  State<InspectView> createState() => _InspectViewState();
}

class _InspectViewState extends State<InspectView> {
  bool _loading = false;
  String _error = '';
  List<Map<String, dynamic>> _mcp = [];
  List<Map<String, dynamic>> _doctor = [];
  List<Map<String, dynamic>> _hooks = [];
  FileActivityResult _files = FileActivityResult.empty;
  GitDiffResult? _diff;
  String _loadedForSession = '';
  bool _actionBusy = false;
  bool _discarded = false;
  WorktreeActionResult? _actionResult;
  // BUILD 42: bumped on every _refresh() call. A deferred (in-flight)
  // request's result/error/loading update is only ever applied if this
  // is still the CURRENT generation when it resolves -- otherwise a
  // stale response for an old session/agent selection can never
  // overwrite what the user has already switched to.
  int _refreshGeneration = 0;

  @override
  void initState() {
    super.initState();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(covariant InspectView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  // BUILD 42: CrewsSession.fromJson() normalizes a blank raw agent to
  // "claude" for backward-compatible display elsewhere -- Inspect must
  // consult the PRESERVED raw selection instead, so a genuinely
  // unselected session shows the honest empty state rather than quietly
  // inspecting Claude.
  String _selectedAgentRaw(CrewsSession session) => session.rawAgent.trim();

  void _maybeLoad() {
    final session = widget.session;
    if (session == null) return;
    // Identity includes the derived raw selection, not just session.id --
    // selecting an assistant on the SAME session must trigger a refresh.
    final identity = '${session.id}::${_selectedAgentRaw(session)}';
    if (_loadedForSession == identity) return;
    _loadedForSession = identity;
    // Switching sessions must not carry the previous session's action state —
    // an action still pending for the old session resolves against its own
    // captured id and no-ops here (see _runAction).
    _actionResult = null;
    _actionBusy = false;
    _discarded = false;
    _refresh();
  }

  Future<void> _runDiscard() async {
    // Defensive: never actually discards in read-only mode, regardless
    // of whether the button that would normally guard this got bypassed.
    if (widget.readOnly) return;
    final session = widget.session;
    if (session == null || _actionBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0C141F),
        title: const Text(
          'Discard this worker\'s work?',
          style: TextStyle(color: Color(0xFFEAF1F7), fontSize: 16),
        ),
        content: Text(
          'This deletes branch ${session.worktreeBranch} and its worktree. '
          'The worker\'s changes are salvaged to this session\'s Artifacts '
          'first, and the conversation is kept - but the branch is gone.',
          style: const TextStyle(color: Color(0xFF8190A5), fontSize: 12.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB3352F),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final actionSessionId = session.id;
    setState(() {
      _actionBusy = true;
      _actionResult = null;
    });
    try {
      final result = await widget.bridge.discardWorktree(actionSessionId);
      if (!mounted || widget.session?.id != actionSessionId) return;
      setState(() {
        _actionResult = result;
        if (result.ok) _discarded = true;
      });
      await _refresh();
    } catch (error) {
      if (!mounted || widget.session?.id != actionSessionId) return;
      setState(() {
        _actionResult = WorktreeActionResult.fromJson({
          'ok': false,
          'error': '$error',
        });
      });
    } finally {
      if (mounted && widget.session?.id == actionSessionId) {
        setState(() => _actionBusy = false);
      }
    }
  }

  Future<void> _runAction(
    Future<WorktreeActionResult> Function(String) action,
  ) async {
    // Defensive: never actually commits/merges in read-only mode,
    // regardless of whether the button that would normally guard this
    // got bypassed.
    if (widget.readOnly) return;
    final session = widget.session;
    if (session == null || _actionBusy) return;
    // Capture the session this action is for — the user can switch tabs during
    // the await, and the result/busy must never bleed onto another session.
    final actionSessionId = session.id;
    setState(() {
      _actionBusy = true;
      _actionResult = null;
    });
    try {
      final result = await action(actionSessionId);
      if (!mounted || widget.session?.id != actionSessionId) return;
      setState(() => _actionResult = result);
      // The diff changes once work is committed/merged — reload it.
      await _refresh();
    } catch (error) {
      if (!mounted || widget.session?.id != actionSessionId) return;
      setState(() {
        _actionResult = WorktreeActionResult.fromJson({
          'ok': false,
          'error': '$error',
        });
      });
    } finally {
      if (mounted && widget.session?.id == actionSessionId) {
        setState(() => _actionBusy = false);
      }
    }
  }

  Future<void> _refresh() async {
    final session = widget.session;
    if (session == null) return;
    // BUILD 42: a NEW selection must always start its own refresh, even
    // while an old one for a different selection is still in flight --
    // bailing out here because `_loading` was already true from that old
    // request silently discarded the new selection's own refresh. The
    // generation counter (not `_loading`) is what protects a stale
    // response from ever overwriting newer state below.
    final generation = ++_refreshGeneration;
    setState(() {
      _loading = true;
      _error = '';
    });
    // A blank/unselected or otherwise unrecognized assistant has no MCP
    // servers, doctor checks, or hooks to ask about -- those three calls
    // are the ones the backend rejects as an unknown agent. Session/
    // project data that has nothing to do with which assistant is chosen
    // (git diff, file activity) still loads either way.
    final agentRaw = _selectedAgentRaw(session);
    final supported = agentRaw.isNotEmpty && _isSupportedInspectAgent(agentRaw);
    try {
      if (supported) {
        final results = await Future.wait([
          widget.bridge.mcpList(agentRaw),
          widget.bridge.agentDoctor(agentRaw),
          widget.bridge.hooksList(agentRaw),
          widget.bridge.gitDiff(session.id),
          widget.bridge.fileActivity(session.id),
        ]);
        if (!mounted || generation != _refreshGeneration) return;
        setState(() {
          _mcp = results[0] as List<Map<String, dynamic>>;
          _doctor = results[1] as List<Map<String, dynamic>>;
          _hooks = results[2] as List<Map<String, dynamic>>;
          _diff = results[3] as GitDiffResult;
          _files = results[4] as FileActivityResult;
        });
      } else {
        final results = await Future.wait([
          widget.bridge.gitDiff(session.id),
          widget.bridge.fileActivity(session.id),
        ]);
        if (!mounted || generation != _refreshGeneration) return;
        setState(() {
          _mcp = [];
          _doctor = [];
          _hooks = [];
          _diff = results[0] as GitDiffResult;
          _files = results[1] as FileActivityResult;
        });
      }
    } catch (error) {
      // Never a raw HttpException, method/path/status, JSON body, or
      // stack trace -- one plain, actionable sentence at this UI boundary
      // only. CrewsBridge's own exceptions keep their real detail for logs
      // and tests; this is strictly a display translation.
      if (mounted && generation == _refreshGeneration) {
        setState(
          () => _error = 'Could not refresh Inspect. Tap Refresh to try again.',
        );
      }
    } finally {
      if (mounted && generation == _refreshGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session == null) {
      return const Center(
        child: Text(
          'Select a session to inspect.',
          style: TextStyle(color: Color(0xFF8190A5)),
        ),
      );
    }
    final agentRaw = _selectedAgentRaw(session);
    final hasSelectedAgent = agentRaw.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          child: Row(
            children: [
              // BUILD 58: this header now also renders inside the Crew
              // workspace's much narrower Work done panel -- Flexible +
              // ellipsis is a no-op at every existing, wider call site
              // (nothing to ellipsize when it already fits) and turns a
              // real RenderFlex overflow there into the same title,
              // truncated instead.
              Flexible(
                child: Text(
                  hasSelectedAgent
                      ? 'Inspect · ${_agentLabel(agentRaw)}'
                      : 'Inspect · Choose an assistant',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFEAF1F7),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              if (_loading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _refresh,
                  icon: const Icon(
                    Icons.refresh,
                    size: 18,
                    color: Color(0xFF8190A5),
                  ),
                ),
            ],
          ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            child: Text(
              _error,
              style: const TextStyle(color: Color(0xFFFFA8B4), fontSize: 12),
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
            children: [
              if (!hasSelectedAgent)
                Padding(
                  key: const ValueKey('inspect-choose-assistant-guidance'),
                  padding: const EdgeInsets.only(bottom: 14),
                  child: const Text(
                    'Choose an assistant in Conversation to inspect its setup.',
                    style: TextStyle(color: Color(0xFF8190A5), fontSize: 12.5),
                  ),
                )
              else if (!_isSupportedInspectAgent(agentRaw))
                Padding(
                  key: const ValueKey('inspect-unsupported-assistant-guidance'),
                  padding: const EdgeInsets.only(bottom: 14),
                  child: const Text(
                    'Choose an assistant for this session to inspect its '
                    'MCP servers, doctor checks, and hooks.',
                    style: TextStyle(color: Color(0xFF8190A5), fontSize: 12.5),
                  ),
                )
              else ...[
                _section(
                  'MCP servers',
                  Icons.dns_outlined,
                  _mcp.isEmpty
                      ? [
                          const _InspectRow(
                            label: 'None configured',
                            detail: '',
                          ),
                        ]
                      : _mcp
                            .map(
                              (m) => _InspectRow(
                                label: (m['name'] ?? '').toString(),
                                detail: (m['detail'] ?? '').toString(),
                              ),
                            )
                            .toList(),
                ),
                _section(
                  'Doctor',
                  Icons.health_and_safety_outlined,
                  _doctor.isEmpty
                      ? [const _InspectRow(label: 'No checks', detail: '')]
                      : _doctor
                            .map(
                              (c) => _InspectRow(
                                label: (c['label'] ?? '').toString(),
                                detail: (c['detail'] ?? '').toString(),
                                ok: c['ok'] == true,
                                showStatus: true,
                              ),
                            )
                            .toList(),
                ),
                _section(
                  'Hooks',
                  Icons.webhook_outlined,
                  _hooks.isEmpty
                      ? [
                          const _InspectRow(
                            label: 'None configured',
                            detail: '',
                          ),
                        ]
                      : _hooks
                            .map(
                              (h) => _InspectRow(
                                label: (h['event'] ?? '').toString(),
                                detail: (h['detail'] ?? '').toString(),
                              ),
                            )
                            .toList(),
                ),
              ],
              _filesSection(),
              _gitDiffSection(),
              if (!widget.readOnly && session.worktreeBranch.isNotEmpty)
                _reviewSection(session),
            ],
          ),
        ),
      ],
    );
  }

  /// Review-and-merge actions, shown only for worker sessions running in an
  /// isolated worktree branch (Priority 1). Lets you commit the worker's work
  /// and merge its branch back into the source repo, right from the diff view.
  Widget _reviewSection(CrewsSession session) {
    final result = _actionResult;
    Color resultColor = const Color(0xFF8190A5);
    if (result != null) {
      if (result.conflicts.isNotEmpty || result.error.isNotEmpty) {
        resultColor = const Color(0xFFFF8A2A);
      } else if (result.ok) {
        resultColor = const Color(0xFF85FF9D);
      }
    }
    if (_discarded) {
      // Work rejected — the branch/worktree are gone; the review controls no
      // longer apply, so show the outcome instead of dead buttons.
      return Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x33201212),
          border: Border.all(color: const Color(0xFF5A2C2C)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.delete_sweep_outlined,
              size: 16,
              color: Color(0xFFFF8A8A),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                result?.note.isNotEmpty == true
                    ? result!.note
                    : 'Worker branch discarded.',
                style: const TextStyle(
                  color: Color(0xFFC9D4E2),
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: const Color(0x33122016),
        border: Border.all(color: const Color(0xFF2C5A3A)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                const Icon(
                  Icons.merge_type,
                  size: 16,
                  color: Color(0xFF85FF9D),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Review & merge',
                  style: TextStyle(
                    color: Color(0xFFEAF1F7),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  '⎇ ${session.worktreeBranch}',
                  style: const TextStyle(
                    color: Color(0xFF8190A5),
                    fontSize: 11,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
            // Wrap (not Row) so the three actions flow to a second line in a
            // narrow pane instead of overflowing.
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _actionBusy
                      ? null
                      : () => _runAction(widget.bridge.commitWorktree),
                  icon: const Icon(Icons.save_outlined, size: 15),
                  label: const Text('Commit changes'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFC9D4E2),
                    side: const BorderSide(color: Color(0xFF2C5A3A)),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                FilledButton.icon(
                  onPressed: _actionBusy
                      ? null
                      : () => _runAction(widget.bridge.mergeWorktree),
                  icon: const Icon(Icons.merge, size: 15),
                  label: const Text('Merge to source'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1E5233),
                    foregroundColor: const Color(0xFFEAF1F7),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _actionBusy ? null : _runDiscard,
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: const Text('Discard'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF8A8A),
                    side: const BorderSide(color: Color(0xFF5A2C2C)),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                if (_actionBusy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
          if (result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
              child: Text(
                result.summary,
                style: TextStyle(color: resultColor, fontSize: 11.5),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 2, 12, 10),
              child: Text(
                'Commit the worker\'s edits, then merge its branch into the '
                'source repo - or Discard to reject it (work is salvaged to '
                'Artifacts first). Conflicts are reported and aborted safely.',
                style: TextStyle(color: Color(0xFF6C7A8C), fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _section(String title, IconData icon, List<Widget> rows) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: const Color(0x660B111A),
        border: Border.all(color: const Color(0xFF1B3B4D)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Icon(icon, size: 16, color: const Color(0xFF27D7F2)),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFFEAF1F7),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          ...rows,
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _filesSection() {
    final rows = <Widget>[];
    final files = _files.files;
    if (files.isEmpty) {
      rows.add(
        const _InspectRow(label: 'No file activity recorded yet', detail: ''),
      );
    } else {
      // Use the backend's authoritative totals (they cover the full set even
      // when the returned list is capped), not counts over the capped list.
      rows.add(
        _InspectRow(
          label: 'Summary',
          detail: '${_files.filesWritten} written · ${_files.filesRead} read',
        ),
      );
      for (final f in files.take(60)) {
        final path = (f['path'] ?? '').toString();
        final writes = f['writes'] is num ? (f['writes'] as num).toInt() : 0;
        final reads = f['reads'] is num ? (f['reads'] as num).toInt() : 0;
        rows.add(_FileRow(path: path, reads: reads, writes: writes));
      }
      final remaining = _files.totalFiles - 60;
      if (remaining > 0) {
        rows.add(_InspectRow(label: '… $remaining more', detail: ''));
      }
    }
    return _section('Files touched', Icons.folder_outlined, rows);
  }

  Widget _gitDiffSection() {
    final diff = _diff;
    final rows = <Widget>[];
    if (diff == null || !diff.ok) {
      // BUILD 42: never display commands._git_diff's (or any other)
      // arbitrary diff.error text -- only ok:true carries actual diff
      // content, so a failed result always maps to one of two fixed,
      // plain messages, never raw fatal/usage process output.
      rows.add(
        _InspectRow(
          label: diff?.error == 'This folder has no Git history to inspect.'
              ? diff!.error
              : "Could not read this folder's Git changes.",
          detail: '',
        ),
      );
    } else {
      if (diff.branch.isNotEmpty) {
        rows.add(_InspectRow(label: 'Branch', detail: '⎇ ${diff.branch}'));
      }
      if (diff.noCommitsYet) {
        // BUILD 46: a valid repository with no commits yet -- explicit,
        // plain state, never the generic failure message. Its real
        // status rows (including untracked files) still render below.
        rows.add(
          const _InspectRow(
            label: 'This repository has no commits yet.',
            detail: '',
          ),
        );
      }
      if (diff.files.isEmpty) {
        rows.add(const _InspectRow(label: 'No changes', detail: ''));
      } else {
        for (final f in diff.files) {
          rows.add(
            _InspectRow(
              label: (f['path'] ?? '').toString(),
              detail: (f['status'] ?? '').toString(),
            ),
          );
        }
      }
      if (diff.diff.trim().isNotEmpty) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF05090F),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF162434)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _DiffText(diff: diff.diff),
              ),
            ),
          ),
        );
      }
      if (diff.truncated) {
        rows.add(
          const _InspectRow(
            label: 'Diff truncated (very large change set)',
            detail: '',
          ),
        );
      }
    }
    return _section('Git diff', Icons.difference_outlined, rows);
  }
}

class _InspectRow extends StatelessWidget {
  const _InspectRow({
    required this.label,
    required this.detail,
    this.ok = true,
    this.showStatus = false,
  });

  final String label;
  final String detail;
  final bool ok;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showStatus) ...[
            Icon(
              ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 14,
              color: ok ? const Color(0xFF85FF9D) : const Color(0xFFFF8A2A),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFFC9D4E2), fontSize: 12),
            ),
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: Text(
                detail,
                style: const TextStyle(
                  color: Color(0xFF8190A5),
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One file in the traceability list: path with a write/read badge and counts.
class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.path,
    required this.reads,
    required this.writes,
  });

  final String path;
  final int reads;
  final int writes;

  @override
  Widget build(BuildContext context) {
    final wrote = writes > 0;
    // Drop a trailing slash so the filename segment is never empty.
    final trimmed = (path.length > 1 && path.endsWith('/'))
        ? path.substring(0, path.length - 1)
        : path;
    final cut = trimmed.lastIndexOf('/');
    final name = cut >= 0 ? trimmed.substring(cut + 1) : trimmed;
    final dir = cut >= 0 ? trimmed.substring(0, cut + 1) : '';
    final short = dir.replaceFirst(RegExp(r'^/home/[^/]+'), '~');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 1),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: wrote ? const Color(0x3385FF9D) : const Color(0x3327D7F2),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              wrote ? 'W' : 'R',
              style: TextStyle(
                color: wrote
                    ? const Color(0xFF85FF9D)
                    : const Color(0xFF27D7F2),
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                children: [
                  if (short.isNotEmpty)
                    TextSpan(
                      text: short,
                      style: const TextStyle(
                        color: Color(0xFF5A6676),
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  TextSpan(
                    text: name,
                    style: const TextStyle(
                      color: Color(0xFFC9D4E2),
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            [
              if (writes > 0) '${writes}w',
              if (reads > 0) '${reads}r',
            ].join(' '),
            style: const TextStyle(color: Color(0xFF8190A5), fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

/// Colorizes a unified diff: additions green, deletions red, hunks cyan.
class _DiffText extends StatelessWidget {
  const _DiffText({required this.diff});

  final String diff;

  @override
  Widget build(BuildContext context) {
    final spans = <TextSpan>[];
    for (final line in diff.split('\n')) {
      Color color = const Color(0xFF9FB0C0);
      if (line.startsWith('+') && !line.startsWith('+++')) {
        color = const Color(0xFF85FF9D);
      } else if (line.startsWith('-') && !line.startsWith('---')) {
        color = const Color(0xFFFF8A8A);
      } else if (line.startsWith('@@')) {
        color = const Color(0xFF27D7F2);
      } else if (line.startsWith('diff ') ||
          line.startsWith('index ') ||
          line.startsWith('+++') ||
          line.startsWith('---')) {
        color = const Color(0xFF6C7A8C);
      }
      spans.add(
        TextSpan(
          text: '$line\n',
          style: TextStyle(color: color),
        ),
      );
    }
    return SelectableText.rich(
      TextSpan(
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 11.5,
          height: 1.4,
        ),
        children: spans,
      ),
    );
  }
}

/// Ask for the one thing a command still needs, in its own small window.
///
/// Deliberately NOT the message box. Writing into the composer overwrote
/// whatever was drafted there, so a mis-click cost you your typing. Asked for
/// directly: "it should have an entry box that opens up that i can add to,
/// instead of just typing run pqpw into the text box."
///
/// Returns the trimmed answer, or null if it was cancelled or left blank.
Future<String?> askCommandSubject(
  BuildContext context, {
  required String title,
  required String question,
  required String hint,
}) async {
  final controller = TextEditingController();
  final answer = await showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        final value = controller.text.trim();
        Navigator.of(context).pop(value.isEmpty ? null : value);
      }

      return AlertDialog(
        backgroundColor: const Color(0xFF0B1118),
        title: Text(title, style: const TextStyle(fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(question, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                hintText: hint,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: submit, child: const Text('Send')),
        ],
      );
    },
  );
  controller.dispose();
  return answer;
}
