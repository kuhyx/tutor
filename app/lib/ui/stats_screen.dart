/// Stats (Anki's Statistics page): Today, the streak calendar, Future due,
/// Reviews, Card counts, Intervals, Answer buttons, True retention and the
/// FSRS Difficulty, Stability and Retrievability graphs, for every subject
/// or one, over a month, a year or everything. Computed on this device from
/// the event log and the cached catalog (`progress/anki_stats.dart`).
library;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/progress/anki_stats.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/ui/learn_tiles.dart';
import 'package:tutor/ui/stats_body.dart';
import 'package:tutor/ui/step_bar.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/cue_chip.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// The Stats screen.
class StatsScreen extends StatefulWidget {
  /// Creates the screen.
  const new({required this.services, this.now, super.key});

  /// Services.
  final TutorServices services;

  /// The clock (tests); null = the wall clock.
  final DateTime Function()? now;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

typedef _Data = (StudyLog, Map<String, String>);

class _StatsScreenState extends State<StatsScreen> {
  late final Load<_Data> _data = Load(Steps.charts, _load);
  String? _subject;
  StatsPeriod _period = StatsPeriod.month;
  bool _byRating = false;

  Future<_Data> _load() async {
    final subjects = (await widget.services.catalog.cached()).values.toList()
      ..sort((a, b) => a.meta.title.compareTo(b.meta.title));
    final events = await widget.services.events.all();
    LoadTrack.current?.at(LoadStep.replay);
    final log = replay(events, cardInfos(subjects));
    return (log, {for (final s in subjects) s.id: s.meta.title});
  }

  static const Map<StatsPeriod, (IconData, String)> _periods = {
    StatsPeriod.month: (Icons.date_range, '1 month'),
    StatsPeriod.year: (Icons.calendar_month_outlined, '1 year'),
    StatsPeriod.all: (Icons.all_inclusive, 'All time'),
  };

  Widget _filters(Map<String, String> titles) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      // The picked subject's title (content) or the all-subjects glyph.
      SizedBox(
        width: 240,
        // '' stands for all subjects: a menu shows no entry for null.
        child: DropdownMenu<String>(
          key: ValueKey(_subject),
          initialSelection: _subject ?? '',
          expandedInsets: EdgeInsets.zero,
          requestFocusOnTap: false,
          onSelected: (v) =>
              setState(() => _subject = v == null || v.isEmpty ? null : v),
          dropdownMenuEntries: [
            const DropdownMenuEntry(
              value: '',
              label: '',
              leadingIcon: Icon(
                Icons.layers_outlined,
                semanticLabel: 'All subjects',
              ),
            ),
            for (final MapEntry(:key, value: title) in titles.entries)
              DropdownMenuEntry(
                value: key,
                label: title,
                labelWidget: ContentText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
      for (final MapEntry(key: p, value: (icon, label)) in _periods.entries)
        GlyphChip(
          icon: icon,
          semanticLabel: label,
          selected: _period == p,
          onSelected: () => setState(() => _period = p),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const SpokenLabel(
        semanticLabel: 'Statistics',
        child: Icon(Icons.query_stats),
      ),
    ),
    body: FutureBuilder<_Data>(
      future: _data.future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return StepCenter(_data.track);
        }
        if (snap.hasError) {
          return PageList(
            children: [
              CueChip(
                kind: CueKind.error,
                semanticLabel: 'Could not load: ${snap.error}',
              ),
            ],
          );
        }
        final (log, titles) = snap.requireData;
        return PageList(
          children: [
            _filters(titles),
            ...statsBody(
              context,
              log.only(_subject),
              now: (widget.now ?? DateTime.now)(),
              period: _period,
              byRating: _byRating,
              onByRating: (v) => setState(() => _byRating = v),
            ),
          ],
        );
      },
    ),
  );
}
