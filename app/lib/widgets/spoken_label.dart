/// Icon-only controls (textgate): the old wording lives on only as the
/// spoken label (screen readers, the browser drivers' aria-label), never
/// painted. A tooltip may only name the glyph in one ledger word
/// (`tooltip_*` keys, kuhy 2026-11-22).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/l10n/gen/app_localizations.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/text_free_theme.dart';

/// Gives [child] exactly [semanticLabel] as its spoken label; its own
/// semantics (an icon's, a badge's number) are folded into it.
class SpokenLabel extends StatelessWidget {
  /// Creates the label.
  const new({
    required this.semanticLabel,
    required this.child,
    this.button = false,
    this.enabled,
    this.onTap,
    this.liveRegion = false,
    this.expanded,
    super.key,
  });

  /// What a screen reader says.
  final String semanticLabel;

  /// The painted part.
  final Widget child;

  /// Announced as a button.
  final bool button;

  /// Enabled state for a [button]; null = not stated.
  final bool? enabled;

  /// The semantic tap, for a [button] whose own action is folded away.
  final VoidCallback? onTap;

  /// Announced when it changes (status cues).
  final bool liveRegion;

  /// Expanded state of a folding header; null = not stated.
  final bool? expanded;

  @override
  Widget build(BuildContext context) => Semantics(
    // A button is its own node: inside a Card (a merging semantic
    // container) it would otherwise fold into the card's label and the
    // drivers could not find or tap it.
    container: button,
    label: semanticLabel,
    button: button,
    enabled: enabled,
    onTap: onTap,
    liveRegion: liveRegion,
    expanded: expanded,
    excludeSemantics: true,
    child: child,
  );
}

/// An icon button with a spoken label, an optional count badge and tint;
/// [filled] for the screen's primary action; [tooltip] picks the one ledger
/// word shown on hover and long-press.
class GlyphButton extends StatelessWidget {
  /// Creates the button.
  const new({
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.count,
    this.tint,
    this.filled = false,
    this.selected = false,
    this.size,
    this.target,
    this.tooltip,
    super.key,
  });

  /// The glyph.
  final IconData icon;

  /// The old wording, spoken only.
  final String semanticLabel;

  /// Tap; null = disabled.
  final VoidCallback? onPressed;

  /// A number shown as a badge on the glyph (due cards, ...); null = none.
  final int? count;

  /// Glyph colour; null = the theme's.
  final Color? tint;

  /// Filled (primary) instead of plain.
  final bool filled;

  /// Shown selected (a toggle that is on).
  final bool selected;

  /// Glyph size; null = the theme's.
  final double? size;

  /// Square tap target (dp); null = the theme's (48).
  final double? target;

  /// The `tooltip_*` ledger word naming the glyph; null = none shown.
  final String Function(AppLocalizations l)? tooltip;

  @override
  Widget build(BuildContext context) {
    final n = count;
    Widget glyph = Icon(icon, color: filled ? null : tint, size: size);
    if (n != null) glyph = CountBadge.on(glyph, count: n, color: tint);
    final t = target;
    // A dense target: exactly t x t, no padding up to the 48 dp default.
    // The dense square is for rows the phone layout has no 48 dp for; the
    // fill is a state colour (refused count). Corner and size else: theme.
    final style = t == null && tint == null
        ? null
        // one-look: dense square, state fill
        : IconButton.styleFrom(
            backgroundColor: filled ? tint : null,
            fixedSize: t == null ? null : Size.square(t),
            minimumSize: t == null ? null : Size.square(t),
            padding: t == null ? null : EdgeInsets.zero,
            tapTargetSize: t == null ? null : MaterialTapTargetSize.shrinkWrap,
          );
    final button = filled
        ? IconButton.filled(
            onPressed: onPressed,
            isSelected: selected,
            style: style,
            icon: glyph,
          )
        : IconButton(
            onPressed: onPressed,
            isSelected: selected,
            style: t == null ? null : style,
            constraints: t == null
                ? const BoxConstraints(
                    minWidth: AppSpacing.xxl,
                    minHeight: AppSpacing.xxl,
                  )
                : null,
            icon: glyph,
          );
    final labeled = SpokenLabel(
      semanticLabel: semanticLabel,
      button: true,
      enabled: onPressed != null,
      onTap: onPressed,
      child: button,
    );
    final word = tooltip;
    // No ledger in scope (a bare test harness): no word to show.
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    if (word == null || l10n == null) return labeled;
    // The spoken label already says it: the word is painted, not spoken.
    return approvedTooltip(
      message: word(l10n),
      excludeFromSemantics: true,
      child: labeled,
    );
  }
}
