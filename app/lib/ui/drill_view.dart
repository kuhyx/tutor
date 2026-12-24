/// Drill mode of the Review screen: the model-free fallback for when Claude
/// is out. The front, then 2-4 option buttons (no typing); after a pick only
/// the right option stays (the header marks right or wrong), then the
/// excerpt and source, and a Next pinned under the page asks for another.
/// On a phone it is ONE page, never paged: the PC only asks questions that
/// fit (`tutor/drill_fit.py`) and [FitCard] shrinks, then scrolls, the rest. Keys: 1-4 pick, Space/Enter next. On Android a button
/// syncs AnkiDroid and reports the minutes it credited.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/drill/drill_session.dart';
import 'package:tutor/editor/card_rules.dart';
import 'package:tutor/relay/request_runner.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/drill_parts.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/layout.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/relay_cue.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/math_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

part 'drill_view_parts.dart';

/// The drill body.
class DrillView extends StatefulWidget {
  /// Creates the view; [unavailable] seeds the banner, [anki] is injectable.
  const new({required this.services, this.unavailable, this.anki, super.key});

  /// Services.
  final TutorServices services;

  /// Claude-out banner to show from the start (the auto-switch).
  final Unavailable? unavailable;

  /// The AnkiDroid sync; default: the Android intent route.
  final AnkiSync? anki;

  @override
  State<DrillView> createState() => _DrillViewState();
}

class _DrillViewState extends State<DrillView> {
  late final DrillSession _run = DrillSession(
    runner: RequestRunner(widget.services.relay),
    unavailable: widget.unavailable,
  );
  late final AnkiSync _anki =
      widget.anki ??
      AnkiSync(relay: widget.services.relay, launcher: ChannelAnkiLauncher());

  @override
  void initState() {
    super.initState();
    unawaited(_run.next());
  }

  @override
  void dispose() {
    _run.dispose();
    // An injected sync outlives this view (the screen may reopen Drill).
    if (widget.anki == null) _anki.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      for (final (i, key) in _digits.indexed)
        SingleActivator(key): () => unawaited(_run.pick(i)),
      const SingleActivator(LogicalKeyboardKey.space): _next,
      const SingleActivator(LogicalKeyboardKey.enter): _next,
    },
    child: Focus(
      autofocus: true,
      child: ListenableBuilder(
        listenable: Listenable.merge([_run, _anki]),
        builder: (context, _) =>
            isCompact(context) ? _phone(context) : _wide(context),
      ),
    ),
  );

  // Phone: the header row, the question on one page (FitCard), Next.
  Widget _phone(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(_run.today),
          const SizedBox(height: AppSpacing.xs),
          Expanded(
            child: FitCard(
              fitKey: (_run.question, _run.answer, _run.stage),
              child: _stage(context),
            ),
          ),
          if (_run.answer != null) _nextBar(),
        ],
      ),
    ),
  );

  Widget _wide(BuildContext context) => Column(
    children: [
      Expanded(
        child: PageList(
          children: [
            _header(_run.today),
            const SizedBox(height: AppSpacing.sm),
            _stage(context),
          ],
        ),
      ),
      if (_run.answer != null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kPageMaxWidth),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: _nextBar(),
          ),
        ),
    ],
  );

  void _next() {
    if (_run.stage == DrillStage.answered) unawaited(_run.next());
  }

  Widget _stage(BuildContext context) {
    final q = _run.question;
    return switch (_run.stage) {
      DrillStage.empty => const SizedBox(
        height: 240,
        child: GlyphEmpty(
          icon: Icons.check_circle_outline,
          semanticLabel:
              'Nothing to drill. No card has enough neighbours to ask '
              'about right now.',
        ),
      ),
      DrillStage.failed => DrillFailed(
        _run.error ?? '',
        _run.retry,
        icon: switch (_run.failure) {
          final f? => failureIcon(f),
          null => null,
        },
      ),
      _ when q == null => switch (_run.runner.track) {
        final track? => StepCenter(track),
        null => const SizedBox.shrink(),
      },
      _ => _question(context, q),
    };
  }

  // The front's card, then the options; after a pick only the right one,
  // the excerpt and the source (the page `tutor/drill_fit.py` budgets).
  Widget _question(BuildContext context, DrillQuestion q) {
    final text = Theme.of(context).textTheme;
    final a = _run.answer;
    final busy = _run.stage == DrillStage.loading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(kDrillFrontPad),
            child: MathText(q.card.front, style: text.titleLarge),
          ),
        ),
        for (var i = 0; i < q.options.length; i++)
          if (a == null || i == a.answerIndex) ...[
            const SizedBox(height: AppSpacing.sm),
            DrillOption(
              q.options[i],
              mark: a == null ? null : true,
              onTap: a == null && !busy ? () => unawaited(_run.pick(i)) : null,
            ),
          ],
        if (a != null) ..._graded(text, a),
      ],
    );
  }

  // Pinned under the page: a long excerpt pushed an inline Next below the
  // fold on a phone (kuhy, 2026-10-15).
  Widget _nextBar() => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: SizedBox(
      width: double.infinity,
      child: SpokenLabel(
        semanticLabel: 'Next (Space)',
        button: true,
        enabled: _run.stage != DrillStage.loading,
        onTap: _next,
        child: FilledButton(
          style: drillButton,
          onPressed: _run.stage == DrillStage.loading ? null : _next,
          child: const Icon(Icons.arrow_forward),
        ),
      ),
    ),
  );
}

const List<LogicalKeyboardKey> _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
];
