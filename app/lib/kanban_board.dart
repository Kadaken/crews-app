// Kanban board view — organizes sessions by workflow phase (Backlog → Planning
// → Implementing → Review → Done) as an alternative to the flat session list,
// with drag-to-move between columns. A session's column is its explicit
// `kanbanPhase` if set (persisted), else an inference from its state
// (CrewsSession.effectiveKanbanPhase). Its own file per the collision-avoidance
// seam; imports main.dart for CrewsSession.
import 'package:flutter/material.dart';

import 'main.dart';

const List<({String id, String label})> kKanbanColumns = [
  (id: 'backlog', label: 'Backlog'),
  (id: 'planning', label: 'Planning'),
  (id: 'implementing', label: 'Implementing'),
  (id: 'review', label: 'Review'),
  (id: 'done', label: 'Done'),
];

const _kBg = Color(0xFF070C12);
const _kSurface = Color(0xFF0C141F);
const _kBorder = Color(0xFF263747);
const _kAccent = Color(0xFF27D7F2);
const _kText = Color(0xFFEAF1F7);
const _kMuted = Color(0xFF8190A5);

Color _phaseColor(String id) => switch (id) {
  'planning' => const Color(0xFF5AA9E6),
  'implementing' => const Color(0xFFFF8A2A),
  'review' => const Color(0xFFB98AFF),
  'done' => const Color(0xFF85FF9D),
  _ => const Color(0xFF6C7A8C),
};

/// Open the board full-screen. [onSelectSession] is invoked (and the board
/// popped) when a card is tapped; [onSetPhase] persists a drag.
Future<void> showKanbanBoard(
  BuildContext context, {
  required List<CrewsSession> sessions,
  required String? activeSessionId,
  required void Function(String sessionId) onSelectSession,
  required Future<void> Function(String sessionId, String phase) onSetPhase,
  Future<List<CrewsSession>> Function()? fetchSessions,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: _kBg,
      child: _KanbanBoard(
        sessions: sessions,
        activeSessionId: activeSessionId,
        onSelectSession: onSelectSession,
        onSetPhase: onSetPhase,
        fetchSessions: fetchSessions,
      ),
    ),
  );
}

class _KanbanBoard extends StatefulWidget {
  const _KanbanBoard({
    required this.sessions,
    required this.activeSessionId,
    required this.onSelectSession,
    required this.onSetPhase,
    this.fetchSessions,
  });

  final List<CrewsSession> sessions;
  final String? activeSessionId;
  final void Function(String sessionId) onSelectSession;
  final Future<void> Function(String sessionId, String phase) onSetPhase;

  /// Returns the current authoritative session list. Called on open and after
  /// each move so the board (a dialog route that the parent's setState can't
  /// reach) reflects the persisted truth rather than a frozen open-time snapshot.
  final Future<List<CrewsSession>> Function()? fetchSessions;

  @override
  State<_KanbanBoard> createState() => _KanbanBoardState();
}

class _KanbanBoardState extends State<_KanbanBoard> {
  // The board owns its own session list (seeded from the open-time snapshot and
  // refreshed via fetchSessions) because it's a separate dialog route the
  // parent's setState never rebuilds.
  late List<CrewsSession> _sessions = widget.sessions;
  // Optimistic phase overrides so a dropped card moves instantly, before the
  // server round-trip / list refresh lands. Cleared once the refresh confirms.
  final Map<String, String> _localPhase = {};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final fetch = widget.fetchSessions;
    if (fetch == null) return;
    try {
      final fresh = await fetch();
      if (mounted) setState(() => _sessions = fresh);
    } catch (_) {
      // Keep the current snapshot if a refresh fails.
    }
  }

  String _phaseOf(CrewsSession s) => _localPhase[s.id] ?? s.effectiveKanbanPhase;

  Future<void> _move(String sessionId, String phase) async {
    setState(() => _localPhase[sessionId] = phase);
    try {
      await widget.onSetPhase(sessionId, phase);
      // Re-read the authoritative list, then drop the optimistic override so a
      // later real change to this session can't be masked by a stale override.
      await _refresh();
      if (mounted) setState(() => _localPhase.remove(sessionId));
    } catch (_) {
      // Revert the optimistic move if the persist failed.
      if (mounted) setState(() => _localPhase.remove(sessionId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
          decoration: const BoxDecoration(
            color: _kSurface,
            border: Border(bottom: BorderSide(color: _kBorder)),
          ),
          child: Row(
            children: [
              const Icon(Icons.view_kanban_outlined, color: _kAccent, size: 20),
              const SizedBox(width: 10),
              const Text(
                'Board',
                style: TextStyle(
                  color: _kText,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${_sessions.length} sessions',
                style: const TextStyle(color: _kMuted, fontSize: 12),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Close board',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: _kMuted),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final column in kKanbanColumns) _column(column)],
            ),
          ),
        ),
      ],
    );
  }

  Widget _column(({String id, String label}) column) {
    final cards = _sessions.where((s) => _phaseOf(s) == column.id).toList()
      ..sort((a, b) => b.updatedAtIso.compareTo(a.updatedAtIso));
    final accent = _phaseColor(column.id);
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => true,
      onAcceptWithDetails: (details) => _move(details.data, column.id),
      builder: (context, candidate, rejected) {
        final active = candidate.isNotEmpty;
        return Container(
          width: 250,
          margin: const EdgeInsets.only(right: 12),
          decoration: BoxDecoration(
            color: active ? const Color(0x1A27D7F2) : const Color(0x66101722),
            border: Border.all(
              color: active ? _kAccent : _kBorder,
              width: active ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      column.label,
                      style: const TextStyle(
                        color: _kText,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B1520),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: _kBorder),
                      ),
                      child: Text(
                        '${cards.length}',
                        style: const TextStyle(color: _kMuted, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
              // Cap the column height so the board never overflows vertically;
              // long columns scroll internally. Clamp so a very short window
              // can't produce a negative constraint (which crashes layout).
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (MediaQuery.sizeOf(context).height - 180).clamp(
                    120.0,
                    double.infinity,
                  ),
                ),
                child: cards.isEmpty
                    ? _emptyDropHint(active)
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                        children: [for (final s in cards) _card(s)],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _emptyDropHint(bool active) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 20),
    child: Text(
      active ? 'Drop here' : 'No sessions',
      style: TextStyle(
        color: active ? _kAccent : const Color(0xFF4A5666),
        fontSize: 11,
      ),
    ),
  );

  Widget _card(CrewsSession session) {
    final isActive = session.id == widget.activeSessionId;
    final card = _SessionCard(session: session, highlighted: isActive);
    return Draggable<String>(
      data: session.id,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: 234,
          child: _SessionCard(session: session, highlighted: true),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: card),
      child: GestureDetector(
        onTap: () {
          Navigator.of(context).pop();
          widget.onSelectSession(session.id);
        },
        child: card,
      ),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.session, required this.highlighted});

  final CrewsSession session;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0B121C),
        border: Border.all(
          color: highlighted ? _kAccent : const Color(0xFF1B2A3A),
        ),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            session.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _kText,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                session.agentLabel,
                style: const TextStyle(color: _kAccent, fontSize: 10.5),
              ),
              if (session.turnCount > 0) ...[
                const SizedBox(width: 8),
                Text(
                  '${session.turnCount} turn${session.turnCount == 1 ? '' : 's'}',
                  style: const TextStyle(color: _kMuted, fontSize: 10.5),
                ),
              ],
              const Spacer(),
              Text(
                session.relativeUpdatedAt,
                style: const TextStyle(color: Color(0xFF5A6676), fontSize: 10),
              ),
            ],
          ),
          if (session.worktreeBranch.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              '⎇ ${session.worktreeBranch}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _kMuted,
                fontSize: 10,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
