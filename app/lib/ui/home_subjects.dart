/// Home's subject list: finished subjects (completed, review only) go after
/// the rest and stay hidden behind one glyph until it is pressed (kuhy,
/// 2026-12-06); each part lists the subjects closest to every card having
/// had its tutor session first ([byWorkLeft], kuhy, 2026-12-14); on a wide
/// window the list pages to fit it, like the phone's grid, so no subject
/// needs a scroll to reach.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/home/home_snapshot.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/progress/session_work.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/fit_pages.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// Every module mastered, or kept for review only: nothing left to learn.
bool isFinished(SubjectEntry s) => switch (s.meta.status) {
  SubjectStatus.completed || SubjectStatus.reviewOnly => true,
  _ => false,
};

/// Home's subjects in list order: [open] ones, then the finished [done]
/// ones, listed only while [showDone]. Each part runs from the fewest cards
/// left for a tutor session to the most ([byWorkLeft]).
class SubjectList {
  /// Splits [subjects] and orders each part by [work] (subject id -> it).
  factory of(
    Iterable<SubjectEntry> subjects, {
    required bool showDone,
    Map<String, SessionWork> work = const {},
  }) {
    List<SubjectEntry> part({required bool finished}) =>
        [
          for (final s in subjects)
            if (isFinished(s) == finished) s,
        ]..sort(
          (a, b) => byWorkLeft(
            (work[a.id], a.meta.title),
            (work[b.id], b.meta.title),
          ),
        );
    return SubjectList._(
      open: part(finished: false),
      done: part(finished: true),
      showDone: showDone,
    );
  }

  const new _({required this.open, required this.done, required this.showDone});

  /// Still being drafted, taught or failed.
  final List<SubjectEntry> open;

  /// Finished ([isFinished]), shown or not.
  final List<SubjectEntry> done;

  /// The finished ones are listed.
  final bool showDone;

  /// What the list shows, in order.
  List<SubjectEntry> get listed => [...open, if (showDone) ...done];
}

/// Spoken label of the show/hide-finished glyph.
String completedLabel(int count, {required bool shown}) =>
    '${shown ? 'Hide' : 'Show'} completed ($count)';

/// The glyph that shows or hides the [count] finished subjects.
class CompletedToggle extends StatelessWidget {
  /// Creates the glyph.
  const new({
    required this.count,
    required this.shown,
    required this.onPressed,
    super.key,
  });

  /// Finished subjects.
  final int count;

  /// They are listed now.
  final bool shown;

  /// Flips [shown].
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: GlyphButton(
      key: const ValueKey('completed-toggle'),
      icon: shown ? Icons.verified : Icons.verified_outlined,
      semanticLabel: completedLabel(count, shown: shown),
      count: count,
      tint: AppPalette.success,
      selected: shown,
      tooltip: (l) => l.tooltip_completed,
      onPressed: onPressed,
    ),
  );
}

/// The phone grid's cell for [CompletedToggle].
class CompletedTile extends StatelessWidget {
  /// Creates the cell.
  const new({
    required this.count,
    required this.shown,
    required this.onPressed,
    super.key,
  });

  /// Finished subjects.
  final int count;

  /// They are listed now.
  final bool shown;

  /// Flips [shown].
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SpokenLabel(
    semanticLabel: completedLabel(count, shown: shown),
    button: true,
    onTap: onPressed,
    child: Card(
      key: const ValueKey('completed-tile'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: shown ? Theme.of(context).colorScheme.secondaryContainer : null,
      child: InkWell(
        onTap: onPressed,
        child: Center(
          child: CountBadge.on(
            Icon(
              shown ? Icons.verified : Icons.verified_outlined,
              size: 40,
              color: AppPalette.success,
            ),
            count: count,
            color: AppPalette.success,
          ),
        ),
      ),
    ),
  );
}

/// Home on a wide window: [first] (today) on the left; on the right the
/// [subjects] page to fit the window ([FitPages]), with [footer] (the
/// new-subject field) under them, always in view. Below [kTwoColumns] wide,
/// one scrolling column as [TwoColumnPage] has.
class HomeColumns extends StatelessWidget {
  /// Creates the page.
  const new({
    required this.first,
    required this.subjects,
    required this.footer,
    super.key,
  });

  /// Today's counters and buttons.
  final List<Widget> first;

  /// The subject list, paged.
  final List<Widget> subjects;

  /// Under the list on every page.
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (box.maxWidth < kTwoColumns) {
        return PageList(children: [...first, ...subjects, ...footer]);
      }
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kTwoColumnMaxWidth),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: first,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xl),
                Expanded(
                  flex: 3,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Loose: a short list keeps the field right under it.
                      Flexible(child: FitPages(children: subjects)),
                      ...footer,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
