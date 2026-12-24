/// The module gate in the app (curriculum §6, kuhy 2026-11-22): a refusal
/// naming `gate_cards` opens that review at once; once every card is
/// passed, the ratings are flushed and the same request goes out again, so
/// the next module's first card starts with no extra click. Cards read
/// without Claude (`gate_unchecked`) pass by its check only: when they are
/// all that is left, the list of them opens instead and nothing is resent.
/// The retained gate (`retained_due`) rides on the same review: its cards
/// are other subjects' (`subject/card` keys) and come first. A refusal that
/// opens nothing is never silent: a snack names the subject that waits.
library;

import 'dart:developer';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/log/fsrs_fold.dart' show subjectOf;
import 'package:tutor/relay/blocked.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/session/unchecked_gate.dart';
import 'package:tutor/widgets/cue_chip.dart';

/// What became of a gate review.
enum GateOutcome {
  /// Every card passed.
  passed,

  /// Left before the end: the cards still wait.
  left,

  /// Nothing to review (the log already shows every card passed).
  empty,

  /// Only cards waiting for Claude's check hold it (their list opened).
  held,
}

/// How many times one request goes round the gate by itself: a review, the
/// request again, and one retry for a worker that has not seen the
/// ratings yet. Never a loop.
const int gateRounds = 3;

/// The blocked result in [status] that names cards to review, if any.
Blocked? gateOf(RelayStatus status) => switch (status) {
  RelayFailed(:final blocked?) when blocked.gated => blocked,
  _ => null,
};

/// Opens the review of [blocked]'s `gate_cards` (minus any passed since);
/// [hint] is the screen's subject when the result names none.
Future<GateOutcome> runGate(
  BuildContext context,
  TutorServices s,
  Blocked blocked, {
  String? hint,
  DateTime Function() now = DateTime.now,
}) async {
  final subjects = await s.catalog.cached();
  final id = blocked.subjectId(subjects, hint: hint);
  if (id == null) return GateOutcome.empty;
  if (blocked.heldUnchecked) {
    final cards = subjects[id]?.cards ?? const {};
    final fronts = {
      for (final c in blocked.gateUnchecked) c: cards[c]?.front ?? c,
    };
    if (!context.mounted) return GateOutcome.held;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            UncheckedGateScreen(services: s, subject: id, fronts: fronts),
      ),
    );
    return GateOutcome.held;
  }
  final items = await gateItems(
    catalog: s.catalog,
    events: s.events,
    subject: id,
    cards: blocked.gateCards,
    now: now().toUtc(),
  );
  if (items.isEmpty || !context.mounted) return GateOutcome.empty;
  // The retained gate's cards lead: the review is named after their subject.
  final title = blocked.retainedDue > 0
      ? items.first.subjectTitle
      : blocked.moduleTitle ?? blocked.subjectTitle ?? subjects[id]?.meta.title;
  final passed = await openGateReview(
    context,
    s,
    GateReview(subject: id, items: items, title: title),
  );
  return passed ? GateOutcome.passed : GateOutcome.left;
}

/// Sends the review's ratings, so the worker sees them before the next
/// request; offline they stay queued (the worker then refuses again and
/// the review glyph stays).
Future<void> flushRatings(TutorServices s) async {
  try {
    await s.events.flush();
  } on Exception catch (error) {
    log('gate flush failed; ratings kept queued', level: 800, error: error);
  }
}

/// Runs [send] and walks the module gate: each gated refusal opens its
/// review, and a passed review sends the request again (at most
/// [gateRounds] times). Returns the last status.
Future<RelayStatus> throughGate(
  BuildContext context,
  TutorServices s,
  Future<RelayStatus> Function() send, {
  String? hint,
  DateTime Function() now = DateTime.now,
}) async {
  var status = await send();
  for (var round = 0; round < gateRounds; round++) {
    final blocked = gateOf(status);
    if (blocked == null || !context.mounted) break;
    final outcome = await runGate(context, s, blocked, hint: hint, now: now);
    // Left early: the review glyph stays. Empty twice: the worker still
    // has not seen the ratings; the glyph stays rather than loop.
    if (outcome == GateOutcome.left || outcome == GateOutcome.held) break;
    if (outcome == GateOutcome.empty && round > 0) {
      final waiting = await _waitingIn(s, blocked, hint: hint);
      if (context.mounted) _sayWaiting(context, blocked, waiting);
      break;
    }
    await flushRatings(s);
    if (!context.mounted) break;
    status = await send();
  }
  return status;
}

// The title of the subject whose card [blocked] waits for: the first gate
// card's own (`subject/card`, the retained gate), else the refusal's.
Future<String?> _waitingIn(
  TutorServices s,
  Blocked blocked, {
  String? hint,
}) async {
  final subjects = await s.catalog.cached();
  final first = blocked.gateCards.first;
  final id = first.contains('/')
      ? subjectOf(first)
      : blocked.subjectId(subjects, hint: hint);
  return subjects[id]?.meta.title ?? blocked.subjectTitle;
}

// The review glyph beside the waiting subject's title: before, the button
// spun and came back as it was, saying nothing (kuhy, 2026-12-24).
void _sayWaiting(BuildContext context, Blocked blocked, String? title) =>
    showCueSnack(
      context,
      CueKind.blocked,
      '${blocked.text()} ${title ?? 'It'} is not ready here yet; try again '
      'in a moment.',
      icon: Icons.style,
      trailing: [
        if (title != null)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: AppSpacing.sm),
              child: Text(title),
            ),
          ),
      ],
    );
