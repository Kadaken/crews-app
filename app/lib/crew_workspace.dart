// BUILD 50 (crew-mode item 2): the single-screen crew shell. Replaces the
// cramped Relay project layout -- squeezed alongside the file explorer and
// viewer, capped well under the window's real width -- with one Crews-
// styled operations desk that uses the whole window: a fixed Crew rail,
// a Coordinator role panel (truthfully empty for now), and the existing
// Architect/Builder full chat panels, unchanged in behaviour.
//
// Colors duplicated from main.dart's own (library-private) palette rather
// than imported, since Dart can't reach across a leading-underscore name
// from a different file. Values are copied exactly, not reinvented.
import 'package:flutter/material.dart';

const Color _bg = Color(0xFF070C12);
const Color _panelBg = Color(0xFF0D131D);
const Color _border = Color(0xFF263747);
const Color _text = Color(0xFFEAF1F7);
const Color _muted = Color(0xFF8190A5);
const Color _orange = Color(0xFFFF8A2A); // Coordinator (existing orange)
const Color _accent = Color(
  0xFF27D7F2,
); // Architect/Work done (main.dart's own _accent)
const Color _green = Color(
  0xFF33FF44,
); // Builder/Files (main.dart's own _green)

const double kCrewRailWidth = 232;

/// The visible stop-reason bar: one plain sentence and at most one
/// Continue. Wraps instead of clipping at narrow width or large text.
class CrewStopBar extends StatelessWidget {
  const CrewStopBar({
    super.key,
    required this.text,
    required this.showContinue,
    required this.canContinue,
    this.onContinue,
  });

  final String text;
  final bool showContinue;
  final bool canContinue;
  final VoidCallback? onContinue;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('crew-stop-bar'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: _panelBg,
        border: Border(bottom: BorderSide(color: _border)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Text(
              text,
              key: const ValueKey('crew-stop-bar-text'),
              style: const TextStyle(color: _text, fontSize: 12),
            ),
          ),
          if (showContinue)
            OutlinedButton(
              key: const ValueKey('crew-continue'),
              onPressed: canContinue ? onContinue : null,
              child: const Text('Continue', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

/// BUILD 58: a role's live content, foldable into a thin labelled drawer
/// in its OWN existing slot -- never moves layout ownership out of the
/// caller (the real Relay side-by-side/stacked layout keeps its own
/// split-drag, swap and layout-switch controls; this only wraps the
/// content each of ITS slots already holds). [child] stays mounted at all
/// times via [Offstage] so a half-typed composer, scroll position, and a
/// live streaming turn all survive a fold/unfold round trip untouched --
/// folding never rebuilds, resends or otherwise disturbs [child]'s own
/// State. [axis] picks whether the folded drawer is a thin vertical strip
/// (side-by-side layout, each role beside the other) or a thin horizontal
/// strip (stacked layout, each role above/below the other).
class RoleFoldSlot extends StatefulWidget {
  const RoleFoldSlot({
    super.key,
    required this.folded,
    required this.label,
    required this.accent,
    required this.onToggleFold,
    required this.foldKey,
    required this.axis,
    required this.child,
    this.flex = 1,
    this.unfoldedWidth,
  });

  final bool folded;
  final String label;
  final Color accent;
  final VoidCallback onToggleFold;
  final Key foldKey;
  final Axis axis;
  final Widget child;
  final int flex;
  // When set, the unfolded slot is this exact fixed width (e.g. the Crew
  // rail's existing kCrewRailWidth) instead of a flexible Expanded share --
  // for a role whose UNFOLDED size was never flexible either, folding it
  // must not suddenly make it compete with its siblings for space.
  final double? unfoldedWidth;

  static const double drawerThickness = 44;

  @override
  State<RoleFoldSlot> createState() => _RoleFoldSlotState();
}

class _RoleFoldSlotState extends State<RoleFoldSlot> {
  // START 119 correction: a guessed fixed offstage size (640x480) was
  // wrong -- laying a real Scrollable out at a DIFFERENT viewport height
  // than it had a moment ago resets its ScrollPosition (a real Flutter
  // effect the oracle caught, not a guess). The Fold action itself now
  // captures this content's ACTUAL last rendered size, from the real
  // RenderBox, the instant before folding -- so the offstage keep-alive
  // box below always matches the exact dimensions the content had right
  // before it was hidden, never an arbitrary constant.
  final GlobalKey _contentKey = GlobalKey();
  Size? _lastUnfoldedSize;

  // START 120 correction: the generic depth-first scroll-offset
  // capture/restore mechanism (START 119) was working around an unstable
  // GlobalObjectKey elsewhere tearing this content down on every
  // follow-state rebuild -- now that the actual reparenting boundary
  // (`_contentKey`, above) is the only GlobalKey this content needs, real
  // ScrollPositions already survive fold/unfold on their own, the same way
  // they survive any other rebuild. Depth-order pairing of arbitrary
  // descendant scrollables was never a mechanism worth keeping once it
  // was not necessary.
  void _handleFoldPressed() {
    final box = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      _lastUnfoldedSize = box.size;
    }
    widget.onToggleFold();
  }

  // The SizedBox(0, 0) OUTER wrapper is load-bearing: it gives OverflowBox
  // itself a bounded (zero) incoming constraint, so OverflowBox reports a
  // bounded size to ITS parent (a non-flex Column child otherwise gets
  // unbounded height, and OverflowBox's default OverflowBoxFit.max then
  // reports THAT unbounded size upward -- a real "Infinity" layout
  // exception, confirmed by this file's own oracle). The inner
  // OverflowBox still lets its CHILD use the captured real size
  // regardless, which is the whole point: the SAME layout space the
  // content had a moment ago, invisible and inert to everything around
  // it. Falls back to a plausible constant only if this content has
  // never been unfolded yet (e.g. Files/Work done start folded) -- there
  // is no "last real size" to restore in that case, and nothing was ever
  // visibly running to lose.
  Widget get _keptAlive {
    final size = _lastUnfoldedSize ?? const Size(640, 480);
    return SizedBox(
      width: 0,
      height: 0,
      child: Offstage(
        offstage: widget.folded,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          minHeight: 0,
          maxHeight: double.infinity,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: KeyedSubtree(key: _contentKey, child: widget.child),
          ),
        ),
      ),
    );
  }

  Widget _unfoldedStack() {
    return Stack(
      children: [
        Positioned.fill(
          child: KeyedSubtree(key: _contentKey, child: widget.child),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: Tooltip(
            message: 'Fold ${widget.label}',
            child: SizedBox(
              width: 26,
              height: 26,
              child: IconButton(
                key: widget.foldKey,
                padding: EdgeInsets.zero,
                onPressed: _handleFoldPressed,
                icon: Icon(
                  widget.axis == Axis.horizontal
                      ? Icons.chevron_left
                      : Icons.expand_less,
                  size: 16,
                  color: widget.accent,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.folded) {
      if (widget.unfoldedWidth != null) {
        return SizedBox(width: widget.unfoldedWidth, child: _unfoldedStack());
      }
      return Expanded(flex: widget.flex, child: _unfoldedStack());
    }
    final labelText = Text(
      widget.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: widget.accent,
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.6,
      ),
    );
    final unfoldButton = Tooltip(
      message: 'Unfold ${widget.label}',
      child: IconButton(
        key: widget.foldKey,
        onPressed: widget.onToggleFold,
        icon: Icon(
          widget.axis == Axis.horizontal
              ? Icons.chevron_right
              : Icons.expand_more,
          color: widget.accent,
          size: 18,
        ),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
      ),
    );
    if (widget.axis == Axis.horizontal) {
      return SizedBox(
        key: ValueKey('fold-drawer-${widget.label}'),
        width: RoleFoldSlot.drawerThickness,
        child: Container(
          decoration: BoxDecoration(
            color: _panelBg,
            border: Border.all(color: _border),
          ),
          child: Column(
            children: [
              const SizedBox(height: 8),
              unfoldButton,
              const SizedBox(height: 12),
              Expanded(
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Center(child: labelText),
                ),
              ),
              _keptAlive,
            ],
          ),
        ),
      );
    }
    return SizedBox(
      key: ValueKey('fold-drawer-${widget.label}'),
      height: RoleFoldSlot.drawerThickness,
      child: Container(
        decoration: BoxDecoration(
          color: _panelBg,
          border: Border.all(color: _border),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            unfoldButton,
            const SizedBox(width: 10),
            labelText,
            const Spacer(),
            _keptAlive,
          ],
        ),
      ),
    );
  }
}

/// The fixed roster/instrument strip. A long project/status string wraps or
/// ellipsizes inside this fixed width -- it never widens the rail or
/// squeezes a role panel.
class CrewRail extends StatelessWidget {
  const CrewRail({
    super.key,
    required this.projectLabel,
    required this.statusText,
    // BUILD 59: the autopilot controls. All optional with a quiet
    // default (auto unselected, not running, "Paused") so every existing
    // caller/test that never passes them keeps rendering exactly as
    // before.
    this.autoSelected = false,
    this.running = false,
    this.crewStatusText = 'Paused',
    this.onToggleAuto,
    this.onStart,
    this.onPause,
    this.onAllDone,
    this.onClose,
    this.architectWorking = false,
    this.builderWorking = false,
    this.architectFlashing = false,
    this.builderFlashing = false,
  });

  final String projectLabel;
  final String statusText;
  final bool autoSelected;
  final bool running;
  final String crewStatusText;
  final ValueChanged<bool>? onToggleAuto;
  final VoidCallback? onStart;
  final VoidCallback? onPause;
  // BUILD 59, START 126: the Coordinator-approved explicit All done owner
  // action -- a safe pause with a truthfully different reason, never a
  // send/close/stop of anything. Always offered alongside Close whenever
  // the controls are shown, regardless of running state.
  final VoidCallback? onAllDone;
  final VoidCallback? onClose;
  final bool architectWorking;
  final bool builderWorking;
  final bool architectFlashing;
  final bool builderFlashing;

  Widget _workingLight(
    String label,
    Color accent,
    bool working,
    bool flashing,
  ) {
    final color = flashing ? _green : (working ? accent : _muted);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          key: ValueKey('crew-light-${label.toLowerCase()}'),
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final controlsShown = onToggleAuto != null;
    return Container(
      key: const ValueKey('crew-rail'),
      width: kCrewRailWidth,
      decoration: const BoxDecoration(
        color: _panelBg,
        border: Border(right: BorderSide(color: _border)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Crew',
            style: TextStyle(
              color: _text,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            projectLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _text, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Text(
            statusText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _muted, fontSize: 11),
          ),
          if (controlsShown) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: _border),
            const SizedBox(height: 14),
            // Auto/Manual: mutually exclusive, always quiet on its own.
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('crew-mode-manual'),
                    onPressed: autoSelected ? () => onToggleAuto!(false) : null,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: autoSelected ? null : _bg,
                      side: const BorderSide(color: _border),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    child: const Text('Manual', style: TextStyle(fontSize: 11)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('crew-mode-auto'),
                    onPressed: autoSelected ? null : () => onToggleAuto!(true),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: autoSelected ? _bg : null,
                      side: const BorderSide(color: _border),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    child: const Text('Auto', style: TextStyle(fontSize: 11)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: running
                  ? OutlinedButton(
                      key: const ValueKey('crew-pause'),
                      onPressed: onPause,
                      child: const Text(
                        'Pause',
                        style: TextStyle(fontSize: 12),
                      ),
                    )
                  : OutlinedButton(
                      key: const ValueKey('crew-start'),
                      onPressed: autoSelected ? onStart : null,
                      child: const Text(
                        'Start',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Text(
              crewStatusText,
              key: const ValueKey('crew-autopilot-status'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _text,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            _workingLight(
              'Architect',
              _accent,
              architectWorking,
              architectFlashing,
            ),
            const SizedBox(height: 4),
            _workingLight('Builder', _green, builderWorking, builderFlashing),
            if (onAllDone != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  key: const ValueKey('crew-all-done'),
                  onPressed: onAllDone,
                  child: const Text('All done', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
            if (onClose != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  key: const ValueKey('crew-close'),
                  onPressed: onClose,
                  child: const Text('Close', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// One bounded role panel: a header with the role's glyph and sentence-case
/// label in its color, and the role's body beneath. Used for Coordinator,
/// which has no chat pane of its own to carry a header. Architect and
/// Builder are drawn by whatever real Relay layout widget the caller
/// passes as [CrewWorkspace.architectBuilderPanes] instead -- it already
/// carries its own single header per role (via the existing project-chat
/// column's `titleOverride`), so this generic role-panel header is never
/// built for them.
class CrewRolePanel extends StatelessWidget {
  const CrewRolePanel({
    super.key,
    required this.roleKey,
    required this.label,
    required this.icon,
    required this.accent,
    required this.body,
    // BUILD 58: when this panel is itself the child of a RoleFoldSlot,
    // the OUTER Expanded is unwanted -- RoleFoldSlot already supplies its
    // own flexible/fixed sizing. Every existing caller keeps the default.
    this.expand = true,
  });

  final Key roleKey;
  final String label;
  final IconData icon;
  final Color accent;
  final Widget body;
  final bool expand;

  Widget _panel() {
    return Container(
      key: roleKey,
      decoration: BoxDecoration(
        color: _bg,
        border: Border(left: BorderSide(color: accent, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _border)),
            ),
            child: Row(
              children: [
                Icon(icon, color: accent, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return expand ? Expanded(child: _panel()) : _panel();
  }
}

/// Coordinator's truthful empty state: no coordinator session exists in the
/// current Relay pair, so this invents nothing -- no message, no status, no
/// control, no connected agent.
class CoordinatorEmptyBody extends StatelessWidget {
  const CoordinatorEmptyBody({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'No coordinator activity yet.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 13),
        ),
      ),
    );
  }
}

/// The whole crew workspace: Crew rail, Coordinator, then whichever real
/// Relay layout is currently active. [architectBuilderPanes] is the exact
/// production `RelaySideBySideChatColumns`/`_RelayStackedChatColumn`
/// widget the caller (main.dart's `_buildCrewWorkspace`) already built for
/// the persisted layout, complete with its own draggable split/swap or
/// stacked swap/layout-switch controls -- this widget only arranges it
/// next to the rail and Coordinator, it does not rebuild any Relay
/// behaviour.
class CrewWorkspace extends StatefulWidget {
  const CrewWorkspace({
    super.key,
    required this.projectLabel,
    required this.statusText,
    required this.architectBuilderPanes,
    required this.filesPane,
    required this.workDonePane,
    // BUILD 59: autopilot controls, forwarded straight through to
    // CrewRail -- see its own doc comment for the quiet default.
    this.autoSelected = false,
    this.running = false,
    this.crewStatusText = 'Paused',
    this.onToggleAuto,
    this.onStart,
    this.onPause,
    this.onAllDone,
    this.onClose,
    this.architectWorking = false,
    this.builderWorking = false,
    this.architectFlashing = false,
    this.builderFlashing = false,
    this.stopBarText,
    this.showContinue = true,
    this.canContinue = false,
    this.onContinue,
  });

  final String projectLabel;
  final String statusText;
  // BUILD 60: null means nothing to explain, so no bar at all.
  final String? stopBarText;
  final bool showContinue;
  final bool canContinue;
  final VoidCallback? onContinue;
  final Widget architectBuilderPanes;
  // BUILD 58: read-only Files (real project file list/preview) and Work
  // done (real Inspect/Git-diff boundary) content, built by the caller
  // (main.dart, where that state/logic already lives) -- this widget only
  // arranges and folds them, exactly like architectBuilderPanes.
  final Widget filesPane;
  final Widget workDonePane;
  final bool autoSelected;
  final bool running;
  final String crewStatusText;
  final ValueChanged<bool>? onToggleAuto;
  final VoidCallback? onStart;
  final VoidCallback? onPause;
  final VoidCallback? onAllDone;
  final VoidCallback? onClose;
  final bool architectWorking;
  final bool builderWorking;
  final bool architectFlashing;
  final bool builderFlashing;

  @override
  State<CrewWorkspace> createState() => _CrewWorkspaceState();
}

class _CrewWorkspaceState extends State<CrewWorkspace> {
  // In-memory only for this build (per-project persistence is a later
  // queue item). Files and Work done start folded so the existing
  // Architect/Builder workspace is not squeezed by default; Crew and
  // Coordinator start unfolded, unchanged from before this build.
  bool _crewFolded = false;
  bool _coordinatorFolded = false;
  bool _filesFolded = true;
  bool _workDoneFolded = true;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('crew-workspace'),
      color: _bg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RoleFoldSlot(
            folded: _crewFolded,
            label: 'Crew',
            accent: _text,
            onToggleFold: () => setState(() => _crewFolded = !_crewFolded),
            foldKey: const ValueKey('fold-crew'),
            axis: Axis.horizontal,
            unfoldedWidth: kCrewRailWidth,
            child: CrewRail(
              projectLabel: widget.projectLabel,
              statusText: widget.statusText,
              autoSelected: widget.autoSelected,
              running: widget.running,
              crewStatusText: widget.crewStatusText,
              onToggleAuto: widget.onToggleAuto,
              onStart: widget.onStart,
              onPause: widget.onPause,
              onAllDone: widget.onAllDone,
              onClose: widget.onClose,
              architectWorking: widget.architectWorking,
              builderWorking: widget.builderWorking,
              architectFlashing: widget.architectFlashing,
              builderFlashing: widget.builderFlashing,
            ),
          ),
          RoleFoldSlot(
            folded: _coordinatorFolded,
            label: 'Coordinator',
            accent: _orange,
            onToggleFold: () =>
                setState(() => _coordinatorFolded = !_coordinatorFolded),
            foldKey: const ValueKey('fold-coordinator'),
            axis: Axis.horizontal,
            child: CrewRolePanel(
              roleKey: const ValueKey('crew-role-coordinator'),
              label: 'Coordinator',
              icon: Icons.hub_outlined,
              accent: _orange,
              body: const CoordinatorEmptyBody(),
              expand: false,
            ),
          ),
          RoleFoldSlot(
            folded: _filesFolded,
            label: 'Files',
            accent: _green,
            onToggleFold: () => setState(() => _filesFolded = !_filesFolded),
            foldKey: const ValueKey('fold-files'),
            axis: Axis.horizontal,
            child: CrewRolePanel(
              roleKey: const ValueKey('crew-role-files'),
              label: 'Files',
              icon: Icons.folder_open_outlined,
              accent: _green,
              body: widget.filesPane,
              expand: false,
            ),
          ),
          RoleFoldSlot(
            folded: _workDoneFolded,
            label: 'Work done',
            accent: _accent,
            onToggleFold: () =>
                setState(() => _workDoneFolded = !_workDoneFolded),
            foldKey: const ValueKey('fold-work-done'),
            axis: Axis.horizontal,
            child: CrewRolePanel(
              roleKey: const ValueKey('crew-role-work-done'),
              label: 'Work done',
              icon: Icons.fact_check_outlined,
              accent: _accent,
              body: widget.workDonePane,
              expand: false,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.stopBarText != null)
                  CrewStopBar(
                    text: widget.stopBarText!,
                    showContinue: widget.showContinue,
                    canContinue: widget.canContinue,
                    onContinue: widget.onContinue,
                  ),
                Expanded(child: widget.architectBuilderPanes),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
