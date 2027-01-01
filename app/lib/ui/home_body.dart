/// Home's content: today's counters, review and session entry points,
/// subjects, and the new-subject field (glyphs and numbers, no words).
library;

import 'package:design_system/design_system.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/home/lock_subjects.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/session/session_entry.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/ui/approve_drafts.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/fit_parts.dart';
import 'package:tutor/ui/home_archive.dart';
import 'package:tutor/ui/home_counters.dart';
import 'package:tutor/ui/home_fit.dart';
import 'package:tutor/ui/home_subjects.dart';
import 'package:tutor/ui/new_subject_field.dart';
import 'package:tutor/ui/outage_card.dart';
import 'package:tutor/ui/session_kind_glyph.dart';
import 'package:tutor/ui/subject_tile.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Home's body.
class HomeBody extends StatelessWidget {
  /// Creates the body.
  const new({
    required this.data,
    required this.presence,
    required this.runner,
    required this.onReview,
    required this.onDrill,
    required this.onSession,
    required this.onPlan,
    required this.onEdit,
    required this.onPick,
    required this.onNewSubject,
    required this.onFinish,
    required this.showCompleted,
    this.onReviewModule,
    this.onReviewSubject,
    this.onReviewRetained,
    this.archiver,
    this.onFreeChat,
    this.tools = const [],
    super.key,
  });

  /// Buttons and state for the whole page, after the Today card's own.
  final List<Widget> tools;

  /// Starts the free-model chat (the outage banner's glyph).
  final VoidCallback? onFreeChat;

  /// Archives a subject (with undo); its hidden set filters [shown].
  final SubjectArchiver? archiver;

  /// The subjects on Home: [data]'s minus those being archived.
  List<SubjectEntry> get shown => [
    for (final s in data.subjects)
      if (!(archiver?.hidden.value.contains(s.id) ?? false)) s,
  ];

  /// Finished subjects are listed (in memory: hidden on every start).
  final ValueNotifier<bool> showCompleted;

  /// [shown] in list order (fewest cards left for a session first),
  /// finished ones last and hidden unless [showCompleted].
  SubjectList get subjects =>
      SubjectList.of(shown, showDone: showCompleted.value, work: data.work);

  /// Shows or hides the finished subjects.
  void toggleCompleted() => showCompleted.value = !showCompleted.value;

  /// Reviews one subject's due cards (id, title).
  final void Function(String subject, String title)? onReviewSubject;

  /// Reviews the finished subjects' due cards (the retained gate).
  final VoidCallback? onReviewRetained;

  /// Starts a done module's review.
  final ValueChanged<ModuleRef>? onReviewModule;

  /// Snapshot.
  final HomeSnapshot data;

  /// PC presence.
  final ValueNotifier<PcPresence> presence;

  /// Runs subject requests.
  final RequestRunner runner;

  /// Opens Review.
  final VoidCallback onReview;

  /// Opens Review in Drill mode (pick-an-answer, no model).
  final VoidCallback onDrill;

  /// Opens the Session for Home's button.
  final ValueChanged<SessionEntry> onSession;

  /// Opens a subject's plan.
  final ValueChanged<String> onPlan;

  /// Opens a subject's cards.
  final ValueChanged<String> onEdit;

  /// Picks the subject new material comes from.
  final ValueChanged<String> onPick;

  /// Sends "I want to learn...".
  final ValueChanged<String> onNewSubject;

  /// Completed subject: go deeper or review only.
  final void Function(String subject, {required bool goDeeper}) onFinish;

  @override
  Widget build(BuildContext context) {
    final today = data.today;
    final entry = sessionEntry(data.live, data.currentSubject);
    final retained = data.retainedDue > 0 && onReviewRetained != null;
    // Due cards that hold new ones: the lock's LeetCode subjects' do not.
    final holding = data.dueBySubject.entries
        .where((e) => !lockSubjects.contains(e.key))
        .fold(0, (sum, e) => sum + e.value);
    final scheme = Theme.of(context).colorScheme;
    // Wide: today on the left; subjects and a new one on the right.
    final first = <Widget>[
      if (data.offline)
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.sm),
          child: CueChip(
            kind: CueKind.offline,
            semanticLabel: 'Offline: showing the last synced catalog',
          ),
        ),
      PcOfflineBanner(presence),
      OutageCard(today?.unavailable, onFreeChat: onFreeChat),
      AppCard(
        margin: const EdgeInsets.all(AppSpacing.xs),
        padding: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (today == null)
                const Icon(
                  Icons.timer_off_outlined,
                  semanticLabel: siteApp
                      ? 'No time counters in the browser version.'
                      : 'No counters yet (the PC writes them).',
                )
              else ...[
                HomeCounters(today),
                const SizedBox(height: AppSpacing.sm),
                LinearProgressIndicator(
                  value: today.target == 0
                      ? 0
                      : (today.creditedMinutes / today.target).clamp(0, 1),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // The retained gate: a finished subject's due cards come
                  // before anything new, so reviewing them is the main
                  // button (the PC refuses new cards meanwhile).
                  if (retained)
                    GlyphButton(
                      icon: Icons.history_edu,
                      semanticLabel:
                          'Review retained cards (${data.retainedDue})',
                      count: data.retainedDue,
                      tooltip: (l) => l.tooltip_retained,
                      filled: true,
                      onPressed: onReviewRetained,
                    ),
                  GlyphButton(
                    icon: entry.kind.glyph,
                    semanticLabel: entry.semanticLabel,
                    tooltip: entry.kind.word,
                    filled: !retained && holding == 0,
                    onPressed: () => onSession(entry),
                  ),
                  // Every subject's due cards. Nothing due: no button (kuhy,
                  // 2026-10-17). Due cards hold every new card (the PC's
                  // due gate, 2026-12-13), so this is the main button then.
                  if (data.due > 0)
                    GlyphButton(
                      icon: Icons.style,
                      semanticLabel: 'Review (${data.due} due)',
                      count: data.due,
                      tint: scheme.primary,
                      filled: !retained && holding > 0,
                      tooltip: (l) => l.tooltip_review,
                      onPressed: onReview,
                    ),
                  GlyphButton(
                    icon: Icons.touch_app_outlined,
                    semanticLabel: 'Drill',
                    tint: context.statusColors.warning,
                    tooltip: (l) => l.tooltip_drill,
                    onPressed: onDrill,
                  ),
                  if (draftsOf(shown) case final drafts when drafts.isNotEmpty)
                    ApproveDraftsButton(drafts: drafts, runner: runner),
                  ...tools,
                ],
              ),
            ],
          ),
        ),
      ),
    ];
    final list = subjects;
    final tiles = <Widget>[
      if (shown.isEmpty)
        const Padding(
          padding: EdgeInsets.all(AppSpacing.lg),
          child: Icon(
            Icons.lightbulb_outline,
            size: 64,
            semanticLabel: siteApp
                ? 'No subjects yet. Add a deck file below.'
                : 'No subjects yet. Say what you want to learn below.',
          ),
        ),
      for (final s in list.open) _tile(context, s),
      if (list.done.isNotEmpty)
        CompletedToggle(
          count: list.done.length,
          shown: list.showDone,
          onPressed: toggleCompleted,
        ),
      if (list.showDone)
        for (final s in list.done) _tile(context, s),
    ];
    return widthSwitch(
      narrow: (_) => HomeFit(body: this, today: first),
      wide: (_) => HomeColumns(
        first: first,
        subjects: tiles,
        footer: [
          // Writing a new subject needs a model: a deck file stands in.
          if (!siteApp) ...[
            const Divider(height: AppSpacing.xl),
            NewSubjectField(runner: runner, onSubmit: onNewSubject),
          ],
          const Center(child: KuhyCredit()),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, SubjectEntry s) => SubjectTile(
    key: ValueKey('subject-${s.id}'),
    entry: s,
    toReview: data.toReview[s.id],
    tally: data.cardTally[s.id],
    work: data.work[s.id],
    due: data.dueBySubject[s.id] ?? 0,
    onReviewModule: onReviewModule,
    onReviewDue: onReviewSubject == null
        ? null
        : () => onReviewSubject!(s.id, s.meta.title),
    current: s.id == data.currentSubject,
    onPlan: () => onPlan(s.id),
    onEdit: () => onEdit(s.id),
    onPick: () => onPick(s.id),
    onFinish: (goDeeper) => onFinish(s.id, goDeeper: goDeeper),
    onRetry: () => onNewSubject(s.meta.goal),
    onArchive: archiver == null
        ? null
        : () => archiver!.archive(context, s.id, s.meta.title),
  );
}
