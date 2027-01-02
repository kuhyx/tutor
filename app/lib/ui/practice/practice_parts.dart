/// The practice screen's pieces: the task card, a lab run's output and the
/// repo picker. Glyphs only; titles, briefs and output are content.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/practice/practice_requests.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/ui/learn_tiles.dart';
import 'package:tutor/ui/request_status.dart';
import 'package:tutor/ui/sql/data_grid.dart';
import 'package:tutor/ui/sql/rich_md.dart';
import 'package:tutor/ui/sql/sql_editor.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/selectable.dart';

/// The glyph and spoken word of each kind's chip.
const Map<PracticeKind, (IconData, {String spoken})> practiceKindGlyphs = {
  PracticeKind.scenario: (Icons.forum_outlined, spoken: 'Scenario'),
  PracticeKind.ownCode: (Icons.folder_open_outlined, spoken: 'My code'),
  PracticeKind.lab: (Icons.science_outlined, spoken: 'Lab'),
};

/// The kind chips; choosing one opens that kind's task.
class PracticeKindChips extends StatelessWidget {
  /// Creates the chips.
  const new({required this.selected, required this.onSelected, super.key});

  /// The kind shown.
  final PracticeKind selected;

  /// Chooses a kind.
  final ValueChanged<PracticeKind> onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(AppSpacing.sm),
    child: Wrap(
      spacing: AppSpacing.sm,
      children: [
        for (final MapEntry(key: k, value: (icon, spoken: word))
            in practiceKindGlyphs.entries)
          GlyphChip(
            key: ValueKey('kind-${k.wire}'),
            icon: icon,
            semanticLabel: word,
            selected: selected == k,
            onSelected: () => onSelected(k),
          ),
      ],
    ),
  );
}

/// The task: title, brief, criteria, the files it attached.
class PracticeTaskCard extends StatelessWidget {
  /// Creates the card.
  const new(
    this.task, {
    required this.passed,
    this.files = const [],
    super.key,
  });

  /// The task.
  final PracticeTask task;

  /// Passed (sticky).
  final bool passed;

  /// The repo files the task writer attached.
  final List<String> files;

  @override
  Widget build(BuildContext context) => AppCard(
    margin: const EdgeInsets.all(AppSpacing.xs),
    padding: EdgeInsets.zero,
    key: const ValueKey('practice-task'),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                passed ? Icons.verified : Icons.assignment_outlined,
                semanticLabel: passed ? 'Passed' : 'Task',
                color: passed ? context.statusColors.success : null,
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: ContentText(
                  task.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          RichMd(task.briefMd),
          for (final c in task.criteria)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  passed ? Icons.check_box : Icons.check_box_outline_blank,
                  size: AppTextSize.subtitle,
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(child: ContentText(c)),
              ],
            ),
          if (files.isNotEmpty)
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final f in files)
                  ContentScope(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppSpacing.xs,
                      children: [
                        const Icon(Icons.description_outlined, size: 16),
                        Flexible(child: Text(f)),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    ),
  );
}

/// A lab: the code editor, Run, the run's status and its output.
class PracticeLab extends StatelessWidget {
  /// Creates the lab.
  const new({
    required this.runs,
    required this.code,
    required this.run,
    required this.onRun,
    super.key,
  });

  /// The runner of `practice_run`.
  final RequestRunner runs;

  /// The code.
  final TextEditingController code;

  /// The last run, if any.
  final PracticeRun? run;

  /// Runs [code].
  final VoidCallback onRun;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: AppSpacing.sm),
      SqlEditor(controller: code),
      const SizedBox(height: AppSpacing.sm),
      RunnerBuilder(
        runs,
        (_) => FilledButton(
          key: const ValueKey('run'),
          onPressed: runs.canSend ? onRun : null,
          child: const Icon(Icons.play_arrow, semanticLabel: 'Run'),
        ),
      ),
      RequestStatusLine(runs),
      if (run != null) PracticeRunView(run!, key: ObjectKey(run)),
      const SizedBox(height: AppSpacing.md),
    ],
  );
}

/// A lab run: ok or not, the exit code and time, then stdout and stderr.
class PracticeRunView extends StatelessWidget {
  /// Creates the view.
  const new(this.run, {super.key});

  /// The run.
  final PracticeRun run;

  @override
  Widget build(BuildContext context) {
    final r = run;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      key: const ValueKey('practice-run'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              r.ok
                  ? Icons.check_circle_outline
                  : r.timedOut
                  ? Icons.timer_off_outlined
                  : Icons.cancel_outlined,
              semanticLabel: r.ok
                  ? 'Ran'
                  : r.timedOut
                  ? 'Timed out'
                  : 'Failed',
              color: r.ok
                  ? context.statusColors.success
                  : context.statusColors.danger,
            ),
            const SizedBox(width: AppSpacing.sm),
            Text('${r.returncode} · ${r.ms} ms', style: sqlMono),
          ],
        ),
        if (r.stdout.isNotEmpty) Selectable(r.stdout, style: sqlMono),
        if (r.stderr.isNotEmpty)
          Selectable(r.stderr, style: sqlMono.copyWith(color: scheme.error)),
      ],
    );
  }
}

/// kuhy's repos, newest commit first; a tap picks one.
class PracticeRepoList extends StatelessWidget {
  /// Creates the list.
  const new(this.repos, {required this.onPick, super.key});

  /// The repos.
  final List<PracticeRepo> repos;

  /// Picks one.
  final ValueChanged<String>? onPick;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final r in repos)
        ListTile(
          key: ValueKey('repo-${r.name}'),
          leading: const Icon(Icons.folder_outlined),
          title: ContentText(r.name),
          subtitle: ContentText(r.last),
          onTap: onPick == null ? null : () => onPick!(r.name),
        ),
    ],
  );
}
