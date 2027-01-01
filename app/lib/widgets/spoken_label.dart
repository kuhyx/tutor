/// Icon-only controls (textgate): the old wording lives on only as the
/// spoken label (screen readers, the browser drivers' aria-label), never
/// painted. A tooltip may only name the glyph in one ledger word
/// (`tooltip_*` keys, kuhy 2026-11-22).
library;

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
  Widget build(BuildContext context) => FocusReport(
    enabled: button && onTap != null,
    builder: (context, focused) => _semantics(focused),
  );

  Widget _semantics(bool? focused) => Semantics(
    focused: focused,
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
/// [filled] (gold) for the screen's primary action or a toggle that is on;
/// [tooltip] picks the one ledger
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

  /// Glyph colour on the plain button; null = the theme's.
  final Color? tint;

  /// Filled (primary) instead of plain.
  final bool filled;

  /// Shown selected (a toggle that is on).
  final bool selected;

  /// The `tooltip_*` ledger word naming the glyph; null = none shown.
  final String Function(AppLocalizations l)? tooltip;

  @override
  Widget build(BuildContext context) {
    final n = count;
    final on = filled || selected;
    // A ListTile hands its own icon colour down to a filled button too.
    final filledInk = onPressed == null
        ? null
        : Theme.of(context).colorScheme.onPrimary;
    Widget glyph = Icon(icon, color: on ? filledInk : tint);
    if (n != null) glyph = CountBadge.on(glyph, count: n, color: tint);
    final button = on
        ? IconButton.filled(
            onPressed: onPressed,
            isSelected: selected ? true : null,
            icon: glyph,
          )
        : IconButton(onPressed: onPressed, icon: glyph);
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

/// For a [Semantics] that folds its control's own semantics away
/// (excludeSemantics): tells [builder] whether the control inside holds the
/// keyboard focus, so the node still says so (WCAG 2.1.3, 4.1.2). Null when
/// not [enabled]: there is nothing to focus.
class FocusReport extends StatefulWidget {
  /// Creates the report; the child of [builder] must be a focusable control.
  const new({required this.builder, this.enabled = true, super.key});

  /// Builds the semantics node around the control.
  final Widget Function(BuildContext context, bool? focused) builder;

  /// False for a part that is not a control.
  final bool enabled;

  @override
  State<FocusReport> createState() => _FocusReportState();
}

class _FocusReportState extends State<FocusReport> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onFocusChange: (focused) => setState(() => _focused = focused),
    child: widget.builder(context, widget.enabled ? _focused : null),
  );
}
