/// How far a subject is from every card having had its tutor session
/// (kuhy, 2026-12-14): Home lists the subjects closest to that first.
///
/// Done = taught (`card_done`), not recalled: FSRS mastery plays no part.
/// Cards are drafted just in time, one module at a time, so a module with
/// no card yet counts as the subject's mean drafted module ([kCardsPerModule]
/// while none is drafted) and the total is then an estimate.
library;

import 'package:tutor/home/catalog.dart';
import 'package:tutor/model/plan.dart';
import 'package:tutor/progress/card_progress.dart';

/// Cards a module gets when drafted, at most (`cardgen.MAX_CARDS`): the
/// estimate for a module while its subject has none drafted.
const kCardsPerModule = 12;

/// A subject's tutor-session work.
class SessionWork {
  /// Creates the record.
  const new({required this.done, required this.total, this.estimated = false});

  /// Cards taught in a session.
  final int done;

  /// Cards to teach in all: drafted ones (not suspended), plus the estimate
  /// for modules not drafted yet.
  final int total;

  /// [total] counts modules not drafted yet.
  final bool estimated;

  /// Cards still waiting for their session.
  int get left => total - done;

  /// Share of [total] done (0 for none).
  double get share => total == 0 ? 0 : done / total;

  /// `done/total`, `~` before an estimated total.
  String get text => '$done/${estimated ? '~' : ''}$total';

  /// Spoken form of [text].
  String get label =>
      '$done of ${estimated ? 'about ' : ''}$total cards done in a session';
}

/// [s]'s work, [tally] being its drafted cards' (`subjectProgress(...).total`).
SessionWork sessionWork(SubjectData s, Tally tally) {
  final modules = s.plan?.modules ?? const <Module>[];
  final drafted = modules.where((m) => s.cardsOf(m.id).isNotEmpty).length;
  final missing = modules.length - drafted;
  final each = drafted == 0 ? kCardsPerModule : (tally.cards / drafted).round();
  return SessionWork(
    done: tally.taught,
    total: tally.cards + missing * each,
    estimated: missing > 0,
  );
}

/// Home's order of (work, title) pairs: fewest cards [SessionWork.left]
/// first, then the larger share done, then by title; a subject with nothing
/// to teach yet (no plan, no card: still drafting, or failed) after every
/// other.
int byWorkLeft((SessionWork?, String) a, (SessionWork?, String) b) {
  final (wa, ta) = a;
  final (wb, tb) = b;
  final known = (wa, wb);
  if (known case (final x?, final y?) when x.total > 0 && y.total > 0) {
    final left = x.left.compareTo(y.left);
    if (left != 0) return left;
    final share = y.share.compareTo(x.share);
    if (share != 0) return share;
  } else {
    final ka = wa == null || wa.total == 0;
    final kb = wb == null || wb.total == 0;
    if (ka != kb) return ka ? 1 : -1;
  }
  return ta.compareTo(tb);
}
