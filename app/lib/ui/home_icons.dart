/// Home's practice entries.
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/l10n/gen/app_localizations.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/ui/nav.dart';
import 'package:tutor/widgets/spoken_label.dart';
import 'package:tutor/widgets/text_free_theme.dart';

/// Focus, SQL and coach buttons; [go] opens a screen, then refreshes Home.
List<Widget> homeIcons(
  BuildContext context,
  TutorServices s,
  Future<void> Function(Future<void> Function() open) go,
) => [
  // "Focus" is a ledger-approved word: its tooltip stays.
  approvedTooltip(
    message: AppLocalizations.of(context).focus,
    child: IconButton(
      onPressed: () => go(() => openFocus(context, s)),
      icon: Icon(
        Icons.center_focus_strong_outlined,
        semanticLabel: AppLocalizations.of(context).focus,
      ),
    ),
  ),
  GlyphButton(
    icon: Icons.storage_outlined,
    semanticLabel: 'SQL',
    tooltip: (l) => l.tooltip_sql,
    onPressed: () => go(() => openSql(context, s)),
  ),
  GlyphButton(
    icon: Icons.psychology_outlined,
    semanticLabel: 'Coach',
    tooltip: (l) => l.tooltip_coach,
    onPressed: () => go(() => openCoach(context, s)),
  ),
];

/// The PC's heartbeat as a glyph: checking, online, offline (warm).
class PresenceChip extends StatelessWidget {
  /// Creates the glyph.
  const new(this.state, {super.key});

  /// The watched presence.
  final ValueNotifier<PcPresence> state;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<PcPresence>(
    valueListenable: state,
    builder: (context, value, _) {
      final (icon, spoken: label) = switch (value) {
        PcPresence.checking => (Icons.sync, spoken: 'PC: checking'),
        PcPresence.online => (Icons.computer, spoken: 'PC online'),
        PcPresence.offline => (Icons.cloud_off, spoken: 'PC offline'),
      };
      return Center(
        widthFactor: 1,
        heightFactor: 1,
        child: SpokenLabel(
          semanticLabel: label,
          child: Icon(
            icon,
            color: value == PcPresence.offline
                ? context.statusColors.warning
                : null,
          ),
        ),
      );
    },
  );
}
