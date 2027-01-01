/// The app theme without painted tooltips (textgate): the framework's own
/// tooltips (Back, Close, the menu button) stay as spoken labels but never
/// show on long-press or hover. A tooltip kuhy approved opts back in with
/// [approvedTooltip].
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';

/// A wait no pointer ever reaches: hover never shows a tooltip.
const spokenOnlyWait = Duration(days: 365);

/// [base] with tooltips spoken only.
ThemeData textFreeTheme(ThemeData base) => base.copyWith(
  // Room around a badge's digits, so they sit on the fill, not on its edge.
  badgeTheme: base.badgeTheme.copyWith(
    largeSize: AppSpacing.lg,
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
  ),
  tooltipTheme: base.tooltipTheme.copyWith(
    triggerMode: TooltipTriggerMode.manual,
    waitDuration: spokenOnlyWait,
  ),
);

/// A tooltip kuhy approved (text-approvals.json), a one-word `tooltip_*`
/// ledger entry or a loading step's word (`ui/step_bar.dart`): shown on long-press and hover. [excludeFromSemantics] when
/// [child] already speaks its own label.
Widget approvedTooltip({
  required String message,
  required Widget child,
  bool excludeFromSemantics = false,
}) => Tooltip(
  message: message,
  triggerMode: TooltipTriggerMode.longPress,
  waitDuration: const Duration(milliseconds: 500),
  excludeFromSemantics: excludeFromSemantics,
  child: child,
);
