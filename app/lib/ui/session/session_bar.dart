/// The Session screen's card actions (Switch card, Mark card done, Stop
/// here, Edit cards, History, Report a problem) and, on a wide desktop
/// window, the card pane beside the chat that holds them with the title and
/// the day's stats, and the Known dialog (kuhy,
/// 2026-11-22). Glyphs only; the old wording is the spoken label.
library;

import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/session.dart';
import 'package:tutor/site_app.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The wide desktop card pane's width.
const kCardPaneWidth = 300.0;

/// What the card action glyphs do; a null callback greys its glyph.
class CardActions {
  /// Creates the set.
  const new({
    required this.onSwitch,
    required this.onMarkDone,
    required this.onStop,
    required this.onEdit,
    required this.onHistory,
    required this.onReport,
  });

  /// Start another card instead.
  final VoidCallback? onSwitch;

  /// Count the live card as done.
  final VoidCallback? onMarkDone;

  /// End the live session before its card is done (old page's Stop here).
  final VoidCallback? onStop;

  /// Open the card editor.
  final VoidCallback onEdit;

  /// Open History.
  final VoidCallback onHistory;

  /// Report a problem with the whole experience.
  final VoidCallback onReport;

  /// The same set, where a press calls [first] before the action.
  CardActions after(VoidCallback first) {
    VoidCallback then(VoidCallback action) => () {
      first();
      action();
    };
    VoidCallback? maybe(VoidCallback? action) =>
        action == null ? null : then(action);
    return CardActions(
      onSwitch: maybe(onSwitch),
      onMarkDone: maybe(onMarkDone),
      onStop: maybe(onStop),
      onEdit: then(onEdit),
      onHistory: then(onHistory),
      onReport: then(onReport),
    );
  }

  /// The glyphs, in the pane's (and the sheet's) order.
  List<Widget> glyphs(BuildContext context) => [
    GlyphButton(
      icon: Icons.swap_horiz,
      semanticLabel: 'Switch card',
      tooltip: (l) => l.tooltip_switch,
      onPressed: onSwitch,
    ),
    GlyphButton(
      icon: Icons.task_alt,
      semanticLabel: 'Mark card done',
      tint: context.statusColors.success,
      tooltip: (l) => l.tooltip_complete,
      onPressed: onMarkDone,
    ),
    GlyphButton(
      icon: Icons.stop_circle_outlined,
      semanticLabel: 'Stop here',
      tooltip: (l) => l.tooltip_stop,
      onPressed: onStop,
    ),
    if (!siteApp)
      GlyphButton(
        icon: Icons.edit_note,
        semanticLabel: 'Edit cards',
        tooltip: (l) => l.tooltip_edit,
        onPressed: onEdit,
      ),
    GlyphButton(
      icon: Icons.history,
      semanticLabel: 'History',
      tooltip: (l) => l.tooltip_history,
      onPressed: onHistory,
    ),
    if (!siteApp)
      GlyphButton(
        icon: Icons.flag_outlined,
        semanticLabel: 'Report a problem',
        tooltip: (l) => l.tooltip_report,
        onPressed: onReport,
      ),
  ];
}

/// What the session is on: the subject's name, or a lesson's unit.
class SessionTitle extends StatelessWidget {
  /// Creates the title.
  const new(this.title, {this.lead, this.spoken, super.key});

  /// The subject's name (content), or a lesson's unit.
  final String title;

  /// A glyph before the [title] (the pencil of a LeetCode unit).
  final IconData? lead;

  /// What a screen reader says for the [lead] and [title] together.
  final String? spoken;

  @override
  Widget build(BuildContext context) {
    final text = ContentText(
      title,
      style: Theme.of(context).textTheme.titleMedium,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final glyph = lead;
    if (glyph == null) return text;
    return SpokenLabel(
      semanticLabel: spoken ?? title,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(glyph),
          const SizedBox(width: AppSpacing.sm),
          Flexible(child: text),
        ],
      ),
    );
  }
}

/// The wide desktop pane: the title, the day's [stats], the card actions
/// with Known and the session id, and the target card's front.
class SessionCardPane extends StatelessWidget {
  /// Creates the pane for [meta] (null before it arrives).
  const new({
    required this.meta,
    required this.title,
    required this.stats,
    required this.actions,
    super.key,
  });

  /// Session meta.
  final SessionMeta? meta;

  /// The session's title, when known.
  final Widget? title;

  /// The stats and marks; null before the session loads.
  final Widget? stats;

  /// The action glyphs.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(AppSpacing.md) + pageRoom(context),
    children: [
      ?title,
      if (stats != null) ...[const SizedBox(height: AppSpacing.sm), stats!],
      const SizedBox(height: AppSpacing.sm),
      Wrap(children: actions),
      const SizedBox(height: AppSpacing.md),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SpokenLabel(
            semanticLabel: 'Target card',
            child: Icon(Icons.gps_fixed, size: AppTextSize.body),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: ContentText(meta?.card?.front ?? '-')),
        ],
      ),
    ],
  );
}

/// Copies the session id [sid].
Widget copySidButton(String sid) => Builder(
  builder: (context) => GlyphButton(
    icon: Icons.copy_outlined,
    semanticLabel: 'Copy session id',
    onPressed: () => _copy(context, sid),
  ),
);

Future<void> _copy(BuildContext context, String sid) async {
  await Clipboard.setData(ClipboardData(text: sid));
  // Copied: a check glyph, never a sentence.
  if (!context.mounted) return;
  showMark(
    context,
    const CueChip(
      kind: CueKind.ok,
      semanticLabel: 'Session id copied',
      bare: true,
    ),
  );
}

/// The Known glyph: opens [showKnown] for [mastered].
Widget knownGlyph(List<String> mastered) => Builder(
  builder: (context) => GlyphButton(
    icon: Icons.checklist,
    semanticLabel: 'Known',
    tooltip: (l) => l.tooltip_known,
    onPressed: () => showKnown(context, mastered),
  ),
);

/// The known concepts ([mastered], oldest first) as a dialog: the count
/// under a glyph, then the names, newest first.
Future<void> showKnown(BuildContext context, List<String> mastered) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              knownCount(mastered),
              const SizedBox(height: AppSpacing.sm),
              Flexible(
                // Not a ListView: the dialog measures its content's width.
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final c in mastered.reversed) ContentText('• $c'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

/// Known concepts: a glyph and the count of [mastered].
Widget knownCount(List<String> mastered) => SpokenLabel(
  semanticLabel: 'Known',
  child: GlyphStat(Icons.checklist, '${mastered.length}'),
);
