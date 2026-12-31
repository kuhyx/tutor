/// Review (curriculum §5): offline FSRS queue across all subjects (or one
/// subject's, from a Review inside that subject). Front ->
/// reveal mnemonic (on top) + back + excerpt + source link ->
/// Again/Good, or Flag; a struggling card gets the help offer (`struggle_offer.dart`).
/// Keys: Space reveals, 1-2 rate, F flags, Backspace / Ctrl+Z go Back, Esc
/// leaves (wide). [ReviewScreen.drill] opens Drill (`drill_view.dart`)
/// instead: pick-an-answer cards from the PC, no model. On a phone neither
/// has an app bar or the status bar: back is the system swipe.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_line.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/review/review_session.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/drill_view.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/flag_dialog.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/ui/review_answer.dart';
import 'package:tutor/ui/review_end.dart';
import 'package:tutor/ui/status_bar.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/ui/struggle_offer.dart';
import 'package:tutor/util/device.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

part 'review_screen_parts.dart';

/// The Review screen.
class ReviewScreen extends StatefulWidget {
  /// Creates the screen; [now] is injectable for tests.
  const new({
    required this.services,
    this.drill = false,
    this.unavailable,
    this.anki,
    this.module,
    this.dueOnly = false,
    this.gate,
    this.subject,
    this.subjectTitle,
    this.retained = false,
    this.now,
    super.key,
  });

  /// Only the finished subjects' due cards (Home's retained button, the
  /// retained gate).
  final bool retained;

  /// The module gate's cards: Again requeued, and the screen closes
  /// with `true` once every card is passed (the Session then sends Next).
  final GateReview? gate;

  /// Only this subject's due cards (null: every subject's).
  final String? subject;

  /// Its title, for the app bar.
  final String? subjectTitle;

  /// Services.
  final TutorServices services;

  /// Reviews this module (every taught card, Again requeued) instead
  /// of the due queue.
  final ModuleRef? module;

  /// With [module]: only its cards in the due queue now ([moduleDueItems]),
  /// not every card not yet passed.
  final bool dueOnly;

  /// Opens in Drill mode.
  final bool drill;

  /// The "Claude limit" banner for Drill (the auto-switch).
  final Unavailable? unavailable;

  /// Drill's AnkiDroid sync (tests inject; default: the Android intent).
  final AnkiSync? anki;

  /// Clock.
  final DateTime Function()? now;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final Load<ReviewSession> _run = Load(
    widget.module == null ? Steps.charts : Steps.module,
    _start,
  );
  final _focus = FocusNode();
  late final _runner = RequestRunner(widget.services.relay);

  @override
  void initState() {
    super.initState();
    widget.services.presence.start(); // idempotent; Home stops it
  }

  Future<ReviewSession> _start() async {
    final now = widget.now ?? DateTime.now;
    final s = widget.services;
    final module = widget.module;
    final gate = widget.gate;
    final items = gate != null
        ? gate.items
        : module == null
        ? await dueItems(
            catalog: s.catalog,
            events: s.events,
            now: now().toUtc(),
            subject: widget.subject,
            retainedOnly: widget.retained,
          )
        : widget.dueOnly
        ? await moduleDueItems(
            catalog: s.catalog,
            events: s.events,
            module: module,
            now: now().toUtc(),
          )
        : await moduleItems(
            catalog: s.catalog,
            events: s.events,
            module: module,
          );
    return ReviewSession(
      items: items,
      events: s.events,
      requeue: module != null || gate != null,
      now: now,
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    unawaited(_runner.dispose());
    if (!widget.drill) unawaited(_run.future.then((r) => r.dispose()));
    super.dispose();
  }

  Future<void> _flag(ReviewSession run) async {
    final reason = await askFlagReason(context);
    if (reason != null) await run.flag(reason);
    _focus.requestFocus();
  }

  // "Get help": a struggle session on [item], opened over the queue.
  Future<void> _help(ReviewSession run, ReviewItem item) async {
    final status = await _runner.run(
      RequestBody.sessionStart(
        subject: item.subject,
        card: item.cardId,
        struggle: true,
      ).withDevice(deviceName),
    );
    if (status is! RelayDone || !mounted) return;
    run.dismissStruggle();
    await openSession(context, widget.services);
    _focus.requestFocus();
  }

  // Phone: the whole page is the card; no status bar, back is the system
  // edge swipe (kuhy, 2026-12-10). Wide: Esc too.
  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    final body = widget.drill
        ? underPhoneLine(
            widget.services.phone,
            DrillView(
              services: widget.services,
              unavailable: widget.unavailable,
              anki: widget.anki,
            ),
          )
        : _review();
    return StatusBarHidden(
      child: CallbackShortcuts(
        bindings: {
          if (!compact)
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
        },
        child: AppPage(
          name: widget.drill ? 'Drill' : 'Review',
          // Only dialogs type here: the card keeps its room under them.
          resizeToAvoidBottomInset: widget.drill,
          body: compact ? SafeArea(bottom: !widget.drill, child: body) : body,
        ),
      ),
    );
  }

  Widget _review() => FutureBuilder<ReviewSession>(
    future: _run.future,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return StepCenter(_run.track);
      }
      if (snap.hasError) {
        return PageList(
          children: [
            CueChip(
              kind: CueKind.error,
              semanticLabel: 'Could not load: ${snap.error}',
            ),
          ],
        );
      }
      final run = snap.requireData;
      return ListenableBuilder(
        listenable: run,
        builder: (context, _) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): run.reveal,
            for (final g in Grade.choices)
              SingleActivator(gradeKey(g)): () => unawaited(run.rate(g)),
            const SingleActivator(LogicalKeyboardKey.keyF): () =>
                unawaited(_flag(run)),
            for (final k in backKeys) k: () => unawaited(run.back()),
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: Column(
              children: [
                Expanded(child: _body(context, run)),
                if (run.struggling case final item?)
                  Builder(
                    builder: (context) => Padding(
                      padding: backGap(context),
                      child: StruggleOffer(
                        item: item,
                        presence: widget.services.presence.state,
                        runner: _runner,
                        onHelp: () => unawaited(_help(run, item)),
                        onDismiss: () {
                          run.dismissStruggle();
                          _focus.requestFocus();
                        },
                      ),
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
