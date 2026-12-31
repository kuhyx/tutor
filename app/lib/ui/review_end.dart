/// Review's end of run: nothing due / nothing to review, or All done.
library;

import 'package:material_ui/material_ui.dart';
import 'package:tutor/review/review_session.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/review_answer.dart';
import 'package:tutor/widgets/count_badge.dart';

/// The screen once [run] has no card left (or never had one).
class ReviewEnd extends StatelessWidget {
  /// Creates the end state; [module] = a module review, not the due queue.
  const new(this.run, {required this.module, this.title, super.key});

  /// The finished run.
  final ReviewSession run;

  /// A module review.
  final bool module;

  /// What was reviewed (wide only; a phone's page is the card alone).
  final Widget? title;

  @override
  Widget build(BuildContext context) {
    final n = run.cardsDone;
    final empty = run.items.isEmpty;
    return PageList(
      children: [
        ?title,
        SizedBox(
          height: 240,
          child: GlyphEmpty(
            icon: empty ? Icons.event_available : Icons.check_circle_outline,
            semanticLabel: empty
                ? (module
                      ? 'Nothing to review. No card of this module is '
                            'taught yet.'
                      : 'Nothing due. Cards come back here when they are '
                            'due.')
                : 'All done. Reviewed $n card${n == 1 ? '' : 's'}. '
                      'Reviews sync when online.',
            stats: [if (!empty) GlyphStat(Icons.style_outlined, '$n')],
          ),
        ),
        // A mistaken rating on the last card is fixed from here.
        Center(child: ReviewBack(run)),
      ],
    );
  }
}
