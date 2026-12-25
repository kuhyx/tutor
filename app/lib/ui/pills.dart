/// Small rounded labels: a painted [Pill] (content or digits) and the
/// glyph [GlyphPill] (textgate: old wording spoken only).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// A small rounded label. Its [text] is painted: pass content or digits
/// only (use [GlyphPill] for app wording).
class Pill extends StatelessWidget {
  /// Creates the pill; [warn] uses the warning fill.
  const new(this.text, {this.warn = false, super.key});

  /// Label.
  final String text;

  /// Warning colour instead of the muted surface.
  final bool warn;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    heightFactor: 1,
    child: AppPill(
      text,
      tone: warn ? AppPillTone.warning : AppPillTone.neutral,
    ),
  );
}

/// A pill that is a glyph (plus an optional number): the old wording is
/// spoken only (paused, stalled, stopped, archived, PC offline...).
class GlyphPill extends StatelessWidget {
  /// Creates the pill.
  const new({
    required this.icon,
    required this.semanticLabel,
    this.value,
    this.warn = false,
    super.key,
  });

  /// The glyph.
  final IconData icon;

  /// The old wording, spoken only.
  final String semanticLabel;

  /// A number shown next to the glyph; null = none.
  final String? value;

  /// Warning colour instead of the muted surface.
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final tone = warn ? AppPillTone.warning : AppPillTone.neutral;
    return SpokenLabel(
      semanticLabel: semanticLabel,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        heightFactor: 1,
        child: value == null
            // Spoken by the [SpokenLabel] around it.
            ? AppPill.icon(icon, label: '', tone: tone)
            : AppPill(value!, icon: icon, tone: tone),
      ),
    );
  }
}
