/// Pieces of the drill: option buttons, the Claude-out banner, the retry.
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

/// An option button's least height (`OPTION_MIN` in `tutor/drill_fit.py`).
const double kDrillOptionMin = 48;

/// The front's card, inner padding (`FRONT_PAD`).
const double kDrillFrontPad = 12;

/// One line of an option's text (`OPTION_STYLE`).
const double kDrillOptionLine = 20;

/// Above and below an option's text (`OPTION_PAD`).
const double kDrillOptionPad = AppSpacing.sm;

/// One answer option; [mark] true = the right one, false = the wrong pick.
/// Its text is 14 dp on a 20 dp line, as the server's page estimate counts it.
class DrillOption extends StatelessWidget {
  /// Creates the option.
  const new(this.label, {required this.mark, required this.onTap, super.key});

  /// Option text.
  final String label;

  /// True = the right one, false = the wrong pick, null = none.
  final bool? mark;

  /// Pick; null once graded or while a request is out.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fill = switch (mark) {
      true => AppPalette.success,
      false => AppPalette.danger,
      null => null,
    };
    final body = Row(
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
        if (mark != null)
          Icon(mark! ? Icons.check : Icons.close, color: AppPalette.onFill),
      ],
    );
    // A graded (disabled) option keeps its right or wrong colour.
    final style =
        (fill == null ? OutlinedButton.styleFrom : FilledButton.styleFrom)(
          minimumSize: const Size.fromHeight(kDrillOptionMin),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: kDrillOptionPad,
          ),
          disabledBackgroundColor: fill,
          disabledForegroundColor: fill == null ? null : AppPalette.onFill,
        );
    // one-look: small text so all four answers fit one phone page
    return fill == null
        ? OutlinedButton(onPressed: onTap, style: style, child: body)
        : FilledButton(onPressed: null, style: style, child: body);
  }
}

/// The Claude-out pill in the drill's header row: a warning glyph and, when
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
          ? AppPill.icon(icon, label: gone.banner, tone: AppPillTone.warning)
          : AppPill(
              clockNum(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
              icon: icon,
              tone: AppPillTone.warning,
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
