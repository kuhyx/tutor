/// Pieces of the drill: the answer options, the Claude-out banner, the retry.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/ui/code_glyphs.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/date_num.dart';
import 'package:tutor/widgets/math_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// An option's least height (`OPTION_MIN` in `tutor/drill_fit.py`).
const double kDrillOptionMin = 48;

/// The front's card, inner padding (`FRONT_PAD`).
const double kDrillFrontPad = 12;

/// One line of an option's text (`OPTION_STYLE`).
const double kDrillOptionLine = 20;

/// Above and below an option's text (`OPTION_PAD`).
const double kDrillOptionPad = AppSpacing.sm;

/// One answer option, a card that takes a tap; [right] marks the right answer.
/// Its text is 14 dp on a 20 dp line, as the server's page estimate counts it.
class DrillOption extends StatelessWidget {
  /// Creates the option.
  const new(this.label, {required this.right, required this.onTap, super.key});

  /// Option text.
  final String label;

  /// The question is graded and this is its right answer.
  final bool right;

  /// Pick; null once graded or while a request is out.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => AppCard(
    onTap: onTap,
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: kDrillOptionPad,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: kDrillOptionMin - 2 * kDrillOptionPad,
      ),
      child: Row(
        children: [
          Expanded(
            child: MathText(
              label,
              style: const TextStyle(
                fontSize: AppTextSize.label,
                height: kDrillOptionLine / AppTextSize.label,
              ),
            ),
          ),
          if (right)
            Icon(
              Icons.check,
              color: AppTone.success.iconColor(Theme.of(context).colorScheme),
            ),
        ],
      ),
    ),
  );
}

/// The Claude-out mark in the drill's header row: a warning glyph and, when
/// known, the HH:MM it is back; the old banner sentence is the spoken label.
class DrillBanner extends StatelessWidget {
  /// Creates the banner.
  const new(this.gone, {super.key});

  /// Why and until when Claude is out.
  final Unavailable gone;

  @override
  Widget build(BuildContext context) {
    final at = gone.until;
    final icon = unavailableIcon(gone.kind);
    return SpokenLabel(
      semanticLabel: gone.banner,
      liveRegion: true,
      child: at == null
          ? Icon(
              icon,
              color: context.statusColors.warning,
              semanticLabel: gone.banner,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs,
              children: [
                Icon(icon, size: 16, color: context.statusColors.warning),
                Flexible(
                  child: Text(
                    clockNum(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
                  ),
                ),
              ],
            ),
    );
  }
}

/// A failed request: an error cue (the sentence is its spoken label) and
/// a retry glyph.
class DrillFailed extends StatelessWidget {
  /// Creates the block.
  const new(this.error, this.onRetry, {this.icon, super.key});

  /// Error text (spoken only).
  final String error;

  /// The failure's glyph (`code_glyphs.dart`); null = the generic one.
  final IconData? icon;

  /// Sends the failed request again.
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      CueChip(kind: CueKind.error, icon: icon, semanticLabel: error),
      const SizedBox(height: AppSpacing.sm),
      SpokenLabel(
        semanticLabel: 'Retry',
        button: true,
        onTap: () => unawaited(onRetry()),
        child: FilledButton(
          onPressed: () => unawaited(onRetry()),
          child: const Icon(Icons.refresh),
        ),
      ),
    ],
  );
}
