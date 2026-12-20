/// Home's "approve every draft plan" glyph: one `plan_approve` per draft
/// subject, sent one after another through Home's runner. The plan screen's
/// Approve approves that one plan only (kuhy took it for "approve all" with
/// six new drafts waiting, 2026-12-04).
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The subjects among [subjects] whose plan awaits approval.
List<SubjectEntry> draftsOf(Iterable<SubjectEntry> subjects) => [
  for (final s in subjects)
    if (s.meta.status == SubjectStatus.draft) s,
];

/// Approves [drafts] in order, each at the plan revision Home last saw (a
/// plan changed since is a `plan_conflict` for that one, the rest go on).
Future<void> approveAll(RequestRunner runner, List<SubjectEntry> drafts) async {
  for (final s in drafts) {
    await runner.run(RequestBody.planApprove(s.id, s.meta.planRev));
  }
}

/// The glyph, badged with how many drafts it approves; off while any
/// request of Home's runner is in flight, and while its own run lasts.
class ApproveDraftsButton extends StatefulWidget {
  /// Creates the button.
  const new({required this.drafts, required this.runner, super.key});

  /// The draft subjects (non-empty).
  final List<SubjectEntry> drafts;

  /// Home's runner (its status line shows each approval).
  final RequestRunner runner;

  @override
  State<ApproveDraftsButton> createState() => _ApproveDraftsButtonState();
}

class _ApproveDraftsButtonState extends State<ApproveDraftsButton> {
  bool _running = false;

  Future<void> _approve() async {
    setState(() => _running = true);
    await approveAll(widget.runner, widget.drafts);
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.runner.changes,
    builder: (context, _) {
      final n = widget.drafts.length;
      return GlyphButton(
        icon: Icons.done_all,
        semanticLabel: 'Approve all $n draft plans',
        count: n,
        tooltip: (l) => l.tooltip_approve,
        onPressed: _running || widget.runner.busy ? null : _approve,
      );
    },
  );
}
