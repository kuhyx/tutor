/// One subject on Home: status, cards done in a session, modules reviewed,
/// cards recalled, and its actions as glyph
/// buttons (Plan, Cards, Learn this next, Review a done module, Review with
/// the subject's due count, Try again, Go deeper / Review only, Archive).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/progress/progress.dart';
import 'package:tutor/progress/session_work.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/spoken_label.dart';
import 'package:tutor/widgets/status_glyph.dart';

/// A subject's card on Home.
class SubjectTile extends StatelessWidget {
  /// Creates the tile.
  const new({
    required this.entry,
    required this.current,
    required this.onPlan,
    required this.onEdit,
    required this.onPick,
    required this.onFinish,
    required this.onRetry,
    this.toReview,
    this.tally,
    this.work,
    this.onReviewModule,
    this.due = 0,
    this.onReviewDue,
    this.onArchive,
    super.key,
  });

  /// This subject's cards due now.
  final int due;

  /// Reviews only this subject's due cards (shown while [due] > 0).
  final VoidCallback? onReviewDue;

  /// Archives it (hidden, unlearned; Home offers undo).
  final VoidCallback? onArchive;

  /// The subject.
  final SubjectEntry entry;

  /// New material comes from here.
  final bool current;

  /// Opens the plan.
  final VoidCallback onPlan;

  /// Opens the cards.
  final VoidCallback onEdit;

  /// Makes it the current subject.
  final VoidCallback onPick;

  /// Completed: go deeper (true) or review only.
  final ValueChanged<bool> onFinish;

  /// Failed: drafts the plan again.
  final VoidCallback onRetry;

  /// The subject's cards (recalled / total), when folded.
  final Tally? tally;

  /// Its cards done in a session / to do (Home's order), when folded.
  final SessionWork? work;

  /// A done module waiting for its review.
  final ModuleRef? toReview;

  /// Starts that module's review.
  final ValueChanged<ModuleRef>? onReviewModule;

  @override
  Widget build(BuildContext context) {
    final status = entry.meta.status;
    final data = entry.data;
    // `mastered` on the wire is what the app calls "reviewed".
    final (reviewed, total) = data == null ? (0, 0) : masteredOf(data);
    final teaching =
        status == SubjectStatus.active || status == SubjectStatus.completed;
    final review = toReview;
    final cards = tally;
    final session = work;
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      margin: const EdgeInsets.all(AppSpacing.xs),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(
              current ? Icons.check_box : Icons.check_box_outline_blank,
              semanticLabel: current ? 'New material from here' : null,
            ),
            title: ContentText(entry.meta.title),
            subtitle: Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusGlyph(
                  status,
                  detail: entry.meta.error,
                  errorKind: entry.meta.errorKind,
                ),
                // Cards done in a session: what Home orders by.
                if (session != null && session.total > 0)
                  SubjectWorkStat(session),
                // Modules reviewed, and per card a separate stat.
                if (total > 0)
                  SpokenLabel(
                    semanticLabel: '$reviewed/$total modules reviewed',
                    child: GlyphStat(
                      Icons.view_module_outlined,
                      '$reviewed/$total',
                    ),
                  ),
                if (cards != null && cards.cards > 0)
                  SpokenLabel(
                    semanticLabel:
                        '${cards.mastered}/${cards.cards} cards recalled',
                    child: GlyphStat(
                      Icons.psychology_alt_outlined,
                      '${cards.mastered}/${cards.cards}',
                      color: scheme.primary,
                    ),
                  ),
              ],
            ),
            onTap: teaching && !current ? onPick : onPlan,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                if (review != null && onReviewModule != null)
                  GlyphButton(
                    icon: Icons.fact_check_outlined,
                    semanticLabel: 'Review ${review.title}',
                    tint: context.statusColors.success,
                    tooltip: (l) => l.tooltip_review,
                    onPressed: () => onReviewModule!(review),
                  ),
                if (due > 0 && onReviewDue != null)
                  GlyphButton(
                    icon: Icons.style,
                    semanticLabel: 'Review ($due due)',
                    count: due,
                    tint: scheme.primary,
                    tooltip: (l) => l.tooltip_review,
                    onPressed: onReviewDue,
                  ),
                GlyphButton(
                  icon: Icons.account_tree_outlined,
                  semanticLabel: 'Plan',
                  tooltip: (l) => l.tooltip_plan,
                  onPressed: onPlan,
                ),
                if (!siteApp && data != null && data.cards.isNotEmpty)
                  GlyphButton(
                    icon: Icons.view_carousel_outlined,
                    semanticLabel: 'Cards',
                    tooltip: (l) => l.tooltip_cards,
                    onPressed: onEdit,
                  ),
                if (teaching && !current)
                  GlyphButton(
                    icon: Icons.arrow_circle_right_outlined,
                    semanticLabel: 'Learn this next',
                    tint: scheme.primary,
                    tooltip: (l) => l.tooltip_next,
                    onPressed: onPick,
                  ),
                if (status == SubjectStatus.failed &&
                    entry.meta.goal.isNotEmpty)
                  GlyphButton(
                    icon: Icons.restart_alt,
                    semanticLabel: 'Try again',
                    tint: scheme.error,
                    tooltip: (l) => l.tooltip_retry,
                    onPressed: onRetry,
                  ),
                if (!siteApp && status == SubjectStatus.completed) ...[
                  GlyphButton(
                    icon: Icons.keyboard_double_arrow_down,
                    semanticLabel: 'Go deeper',
                    tint: context.statusColors.warning,
                    tooltip: (l) => l.tooltip_deeper,
                    onPressed: () => onFinish(true),
                  ),
                  GlyphButton(
                    icon: Icons.replay,
                    semanticLabel: 'Review only',
                    tint: context.statusColors.success,
                    tooltip: (l) => l.tooltip_review,
                    onPressed: () => onFinish(false),
                  ),
                ],
                if (onArchive != null)
                  GlyphButton(
                    icon: Icons.delete_outline,
                    semanticLabel: 'Archive ${entry.meta.title}',
                    tooltip: (l) => l.tooltip_archive,
                    onPressed: onArchive,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// [work] as `done/total` by a done glyph, spoken in words.
class SubjectWorkStat extends StatelessWidget {
  /// Creates the stat.
  const new(this.work, {this.size, super.key});

  /// What it shows.
  final SessionWork work;

  /// Number size; null = body.
  final double? size;

  @override
  Widget build(BuildContext context) => SpokenLabel(
    semanticLabel: work.label,
    child: GlyphStat(Icons.task_alt, work.text, size: size),
  );
}
