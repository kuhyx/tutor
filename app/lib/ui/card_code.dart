/// A review card's code: monospace sized so [kCardCodeColumns] characters
/// fill one line of a 360 dp phone's card, on [kCardCodeLine] dp lines; the
/// server's phone budget (`tutor/cards.py`) counts on exactly this.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/fit_card.dart';
import 'package:tutor/ui/sql/data_grid.dart';
import 'package:tutor/ui/sql/rich_md.dart';

/// Characters a card's code line may hold (the card rules' limit).
const int kCardCodeColumns = 40;

/// A code line's height (dp) at the phone width.
const double kCardCodeLine = 16;

/// The card's content width on a 360 dp phone (dp).
const double kCardContentWidth = 320;

/// The code block's padding on each side (dp): the shared `AppWell`'s.
const double kCardCodePad = AppSpacing.md - AppSpacing.xs;

// The mono style; no spacing inherited from the body text (its 0.25 dp a
// letter would push the 40th column to a new line).
final TextStyle _mono = sqlMono.copyWith(letterSpacing: 0, wordSpacing: 0);

// A selectable text keeps this much of its width for the caret (dp).
const double _caretMargin = 3;

/// The code style for a text box [width] wide: [kCardCodeColumns] columns
/// fill it, capped at the phone width (a wide window keeps the phone size).
/// [shrink] (`FitCard`'s factor, at most 1) scales it down.
TextStyle cardCodeStyle(double width, {double shrink = 1}) {
  const cap = kCardContentWidth - 2 * kCardCodePad - _caretMargin;
  // A hair under: rounding must never push the last column to a new line.
  final perDp = 0.999 / (kCardCodeColumns * _advance());
  return _mono.copyWith(
    fontSize: math.min(width, cap) * perDp * math.min(1, shrink),
    height: kCardCodeLine / (cap * perDp),
  );
}

// One mono character's advance per 1 of font size.
double _advance() {
  const probe = 100.0;
  final painter = TextPainter(
    text: TextSpan(
      text: '0' * kCardCodeColumns,
      style: _mono.copyWith(fontSize: probe),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final wide = painter.width;
  painter.dispose();
  return wide / kCardCodeColumns / probe;
}

/// The code block of a card ([CodeBlock]) in [cardCodeStyle]; the system
/// font size does not apply (a 40-column line must not wrap), the card's
/// fit-to-page shrink does.
class CardCode extends StatelessWidget {
  /// Creates the block.
  const new(this.code, {super.key});

  /// The code.
  final String code;

  @override
  Widget build(BuildContext context) {
    MediaQuery.textScalerOf(context); // rebuilt when the card shrinks
    final shrink = context.findAncestorStateOfType<FitCardState>()?.scale ?? 1;
    return LayoutBuilder(
      builder: (context, box) => CodeBlock(
        code,
        style: cardCodeStyle(
          box.maxWidth - 2 * kCardCodePad - _caretMargin,
          shrink: shrink,
        ),
        textScaler: TextScaler.noScaling,
      ),
    );
  }
}
