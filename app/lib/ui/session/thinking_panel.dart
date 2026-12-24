/// The tutor's thinking and research (DOCS-contract §6 `trace` / `progress`):
/// a thinking-head toggle on each tutor bubble, and, while a turn is
/// in flight, the busy line with the research steps appearing as they
/// happen (the reasoning itself stays folded until opened).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/session.dart';
import 'package:tutor/model/trace.dart';
import 'package:tutor/ui/session/thinking_glyph.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/util/load_steps.dart';

export 'package:tutor/ui/session/thinking_glyph.dart';

/// A collapsible trace; folded by default. The live turn's panel (the
/// finished tutor bubble uses [ThinkingGlyph] and [ThinkingBody]).
class ThinkingPanel extends StatefulWidget {
  /// Creates the panel. [live]: a turn in flight, whose research steps show
  /// even while folded.
  const new({required this.steps, this.live = false, super.key});

  /// The steps, in order.
  final List<TraceStep> steps;

  /// The turn is still running.
  final bool live;

  @override
  State<ThinkingPanel> createState() => _ThinkingPanelState();
}

class _ThinkingPanelState extends State<ThinkingPanel> {
  bool _open = debugThinkingOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final steps = widget.steps;
    final shown = _open
        ? steps
        : (widget.live
              ? steps.where((s) => s.isTool).toList()
              : const <TraceStep>[]);
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: scheme.outlineVariant, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ThinkingGlyph(
            steps: steps,
            open: _open,
            onToggle: () => setState(() => _open = !_open),
            leading: Icon(
              _open ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: muted,
            ),
          ),
          ThinkingBody(shown),
        ],
      ),
    );
  }
}

/// The busy line of a turn in flight: how far it is (the step bar, its time
/// counted from when the PC took the turn), with its trace so far. Key it by
/// the request id so an opened panel stays open across updates.
class LiveTrace extends StatefulWidget {
  /// Creates the line.
  const new({
    required this.phase,
    this.since,
    this.track,
    this.steps = const [],
    super.key,
  });

  /// Worker phase.
  final Phase phase;

  /// When the turn began (ms since the epoch); null = now.
  final int? since;

  /// How far the turn is, when this screen sent it (it counts from the
  /// press); null = another device's turn, or one from before a restart.
  final LoadTrack? track;

  /// The request's steps so far (`progress`).
  final List<TraceStep> steps;

  @override
  State<LiveTrace> createState() => _LiveTraceState();
}

class _LiveTraceState extends State<LiveTrace> {
  late final LoadTrack _own = LoadTrack(
    Steps.tutorRequest,
    since: switch (widget.since) {
      final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
      null => null,
    },
  );

  LoadTrack get _track => widget.track ?? _own;

  @override
  void initState() {
    super.initState();
    _report();
  }

  @override
  void didUpdateWidget(LiveTrace old) {
    super.didUpdateWidget(old);
    _report();
  }

  // The PC has the turn, also in a phase this build does not know.
  void _report() {
    _track.reach(Steps.ofPhase(widget.phase) ?? LoadStep.claim);
    if (widget.phase == Phase.thinking && widget.steps.any((s) => s.isTool)) {
      _track.reach(LoadStep.research);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      StepBar(_track),
      if (widget.steps.isNotEmpty)
        ThinkingPanel(steps: widget.steps, live: true),
    ],
  );
}

/// The busy line of [busy], with [progress] only when it is that request's
/// and its [track] when this screen sent it; keyed by request id so an opened
/// panel stays open across updates.
Widget liveTrace(Busy busy, LiveProgress? progress, [LoadTrack? track]) =>
    LiveTrace(
      key: ValueKey('live-${busy.rid}'),
      phase: busy.phase,
      since: busy.since,
      track: track,
      steps: progress?.rid == busy.rid ? progress!.steps : const [],
    );
