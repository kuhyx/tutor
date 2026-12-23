/// Review's card face (front; once revealed the mnemonic above it, then the
/// back, its code, excerpt and source) and its one-row answer bar: Flag and
/// Show answer, then Undo, the four ratings (Back's undone rating marked)
/// and Flag; and their keys.
library;

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/editor/card_rules.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/review/review_session.dart';
import 'package:tutor/ui/card_code.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/math_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The rating's glyph: shape and tint both differ per rating.
IconData gradeIcon(Grade g) => switch (g) {
  Grade.again => Icons.replay,
  Grade.hard => Icons.trending_down,
  Grade.good => Icons.check,
  Grade.easy => Icons.bolt,
};

/// The rating's tint.
Color gradeTint(BuildContext context, Grade g) => switch (g) {
  Grade.again => Theme.of(context).colorScheme.error,
  Grade.hard => AppPalette.warning,
  Grade.good => AppPalette.success,
  Grade.easy => AppPalette.accent,
};

/// The rating's word (spoken only).
String gradeLabel(Grade g) => switch (g) {
  Grade.again => 'Again',
  Grade.hard => 'Hard',
  Grade.good => 'Good',
  Grade.easy => 'Easy',
};

/// The digit key for rating [g].
LogicalKeyboardKey gradeKey(Grade g) => switch (g.value) {
  1 => LogicalKeyboardKey.digit1,
  2 => LogicalKeyboardKey.digit2,
  3 => LogicalKeyboardKey.digit3,
  _ => LogicalKeyboardKey.digit4,
};

/// Back's keys on desktop: Backspace or Ctrl+Z.
const backKeys = [
  SingleActivator(LogicalKeyboardKey.backspace),
  SingleActivator(LogicalKeyboardKey.keyZ, control: true),
];

/// The card's inner padding (dp).
const double kCardPad = 12;

/// The card: front; once [revealed], mnemonic (at the very top, the first
/// thing seen: kuhy, 2026-12-23), front, back, code, excerpt, source.
/// The spacing is the server's phone budget (`tutor/cards.py`).
class CardFace extends StatelessWidget {
  /// Creates the face.
  const new(this.card, {required this.revealed, super.key});

  /// The card.
  final StudyCard card;

  /// The answer side shows.
  final bool revealed;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(kCardPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (revealed)
              if (card.mnemonic case final m? when m.isNotEmpty) ...[
                MathText(m, style: text.bodyMedium),
                const SizedBox(height: AppSpacing.sm),
              ],
            MathText(card.front, style: text.titleLarge),
            if (revealed) ...[
              const Divider(height: AppSpacing.md),
              MathText(card.back, style: text.bodyLarge),
              if (card.code case final c? when c.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                CardCode(c),
              ],
              const SizedBox(height: kCardPad),
              ContentText(
                '"${card.excerpt}"',
                style: text.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
              ),
              const SizedBox(height: AppSpacing.xs),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: LinkText(hostOf(card.source), card.source),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The question side's bar height (dp): one row.
const double kQuestionBarHeight = 48;

/// The answer side's bar height (dp): a gap, the earlier-rating strip and
/// one row of Undo, the four ratings and Flag.
const double kAnswerBarHeight = 64;

// The answer row's pieces (dp).
const double _rowHeight = 48;
const double _strip = 12;
const double _gradeWidth = 56;
const double _gradeGap = 4;
const double _sideSlot = 40;
const double _sidePad = AppSpacing.sm; // + the body's 8 = 16 from the edge

/// The question side: a small Flag at the left, the eye pill centred; the
/// answer side: Undo | 1 2 3 4 | Flag, the earlier rating marked above its
/// button. Without [onFlag] (the focus check-in card) no Undo or Flag.
class AnswerBar extends StatelessWidget {
  /// Creates the bar.
  const new(this.run, {required this.onFlag, super.key});

  /// The run.
  final ReviewSession run;

  /// Flag (asks for the reason); null hides Back and Flag.
  final VoidCallback? onFlag;

  @override
  Widget build(BuildContext context) =>
      run.revealed ? _answer(context) : _question();

  Widget? _flag() => switch (onFlag) {
    final flag? => GlyphButton(
      icon: Icons.flag_outlined,
      semanticLabel: 'Flag (F)',
      size: 20,
      target: _sideSlot,
      onPressed: flag,
    ),
    null => null,
  };

  Widget _question() => SizedBox(
    height: kQuestionBarHeight,
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (_flag() case final flag?)
          Align(alignment: AlignmentDirectional.centerStart, child: flag),
        SpokenLabel(
          semanticLabel: 'Show answer (Space)',
          button: true,
          onTap: run.reveal,
          child: FilledButton(
            onPressed: run.reveal,
            style: FilledButton.styleFrom(
              fixedSize: const Size(96, 40),
              minimumSize: const Size(96, 40),
              padding: EdgeInsets.zero,
            ),
            child: const Icon(Icons.visibility_outlined),
          ),
        ),
      ],
    ),
  );

  Widget _answer(BuildContext context) {
    // Back re-shows a card: its earlier rating is the filled one.
    final earlier = run.undoneGrade;
    final lead = earlier ?? Grade.good;
    final grades = [
      for (final (i, g) in Grade.values.indexed) ...[
        if (i > 0) const SizedBox(width: _gradeGap),
        SizedBox(
          width: _gradeWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: _strip,
                child: g != earlier
                    ? null
                    : SpokenLabel(
                        semanticLabel: 'Earlier: ${gradeLabel(g)}',
                        child: Icon(
                          gradeIcon(g),
                          size: _strip,
                          color: gradeTint(context, g),
                        ),
                      ),
              ),
              SizedBox(
                height: _rowHeight,
                child: GradeButton(
                  grade: g,
                  filled: g == lead,
                  onPressed: () => run.rate(g),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
    final flag = _flag();
    final row = flag == null
        ? grades
        : [
            _side(ReviewBack(run, target: _sideSlot)),
            const Spacer(),
            ...grades,
            const Spacer(),
            _side(flag),
          ];
    const need =
        4 * _gradeWidth + 3 * _gradeGap + 2 * _sidePad + 2 * _sideSlot + 8;
    return SizedBox(
      height: kAnswerBarHeight,
      child: LayoutBuilder(
        // Narrower than the row (a large Display size): scaled, not wrapped.
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: box.maxWidth < need ? need : box.maxWidth,
            height: kAnswerBarHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: _sidePad),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: row,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _side(Widget child) => SizedBox(
    width: _sideSlot,
    height: _rowHeight,
    child: Center(child: child),
  );
}

const _gradeSize = Size(_gradeWidth, 40);
const _gradePadding = EdgeInsets.symmetric(horizontal: AppSpacing.xs);

/// One rating: its digit key and glyph, tinted; [filled] = the lead one.
class GradeButton extends StatelessWidget {
  /// Creates the button.
  const new({
    required this.grade,
    required this.filled,
    required this.onPressed,
    super.key,
  });

  /// The rating.
  final Grade grade;

  /// The lead rating (filled instead of outlined).
  final bool filled;

  /// Rates the card.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tint = gradeTint(context, grade);
    // A huge system font scales the face down to the fixed button.
    final face = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${grade.value}'),
          const SizedBox(width: AppSpacing.xs),
          Icon(gradeIcon(grade)),
        ],
      ),
    );
    return SpokenLabel(
      semanticLabel: '${grade.value} ${gradeLabel(grade)}',
      button: true,
      enabled: onPressed != null,
      onTap: onPressed,
      child: filled
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: tint,
                foregroundColor: AppPalette.onFill,
                fixedSize: _gradeSize,
                minimumSize: _gradeSize,
                padding: _gradePadding,
              ),
              child: face,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: tint,
                side: BorderSide(color: tint),
                fixedSize: _gradeSize,
                minimumSize: _gradeSize,
                padding: _gradePadding,
              ),
              child: face,
            ),
    );
  }
}

/// Back to the previously rated card (hidden while there is none).
class ReviewBack extends StatelessWidget {
  /// Creates the button; [target] as [GlyphButton.target].
  const new(this.run, {this.target, super.key});

  /// The run.
  final ReviewSession run;

  /// Square tap target (dp); null = the theme's.
  final double? target;

  @override
  Widget build(BuildContext context) => !run.canBack
      ? const SizedBox.shrink()
      : GlyphButton(
          icon: Icons.undo,
          semanticLabel: 'Back',
          size: target == null ? null : 20,
          target: target,
          onPressed: run.back,
        );
}
