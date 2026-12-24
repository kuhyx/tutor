/// How far a wait is: the step that runs, how many remain, the time waited
/// and a bar with one segment per step. The one loader of the app: no screen
/// draws a bare spinner (`test/ui/no_bare_spinner_test.dart` holds that).
///
/// No words are painted (textgate): the step is a glyph, its sentence is
/// spoken, its one-word name shows on hover and long-press.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/l10n/gen/app_localizations.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/widgets/spoken_label.dart';
import 'package:tutor/widgets/text_free_theme.dart';

/// [d] as a running clock: `0:07`, `12:05`, `1:02:03`.
String waitClock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final (h, m, s) = (d.inHours, d.inMinutes % 60, d.inSeconds % 60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// [d] for a screen reader: `7 seconds`, `2 minutes 5 seconds`.
String _spokenWait(Duration d) {
  String n(int count, String unit) => '$count $unit${count == 1 ? '' : 's'}';
  final (m, s) = (d.inMinutes, d.inSeconds % 60);
  return m == 0 ? n(s, 'second') : '${n(m, 'minute')} ${n(s, 'second')}';
}

/// What a step paints: a glyph and the one word that names it (textgate lets
/// a tooltip have one word; the generated ledger has no room for them all).
typedef StepGlyph = ({IconData icon, String tooltip});

/// The glyph of [step].
StepGlyph stepGlyph(LoadStep step) => switch (step) {
  LoadStep.store => (icon: Icons.storage, tooltip: 'Storage'),
  LoadStep.device => (icon: Icons.devices, tooltip: 'Device'),
  LoadStep.login => (icon: Icons.account_circle_outlined, tooltip: 'Account'),
  LoadStep.token => (icon: Icons.badge_outlined, tooltip: 'Login'),
  LoadStep.keyFetch => (icon: Icons.key, tooltip: 'Key'),
  LoadStep.keyOpen => (icon: Icons.lock_open, tooltip: 'Unlock'),
  LoadStep.keptPlan => (icon: Icons.today, tooltip: 'Plan'),
  LoadStep.meta => (icon: Icons.dns_outlined, tooltip: 'Server'),
  LoadStep.revision => (icon: Icons.tag, tooltip: 'Version'),
  LoadStep.keptSubjects => (icon: Icons.folder_open, tooltip: 'Subjects'),
  LoadStep.subjectList => (icon: Icons.list, tooltip: 'List'),
  LoadStep.subjects => (icon: Icons.library_books_outlined, tooltip: 'Modules'),
  LoadStep.subject => (icon: Icons.menu_book, tooltip: 'Subject'),
  LoadStep.stats => (icon: Icons.bar_chart, tooltip: 'Numbers'),
  LoadStep.prefs => (icon: Icons.tune, tooltip: 'Settings'),
  LoadStep.live => (icon: Icons.sensors, tooltip: 'Live'),
  LoadStep.unsent => (icon: Icons.cloud_upload_outlined, tooltip: 'Offline'),
  LoadStep.logPush => (icon: Icons.upload, tooltip: 'Answers'),
  LoadStep.logDevices => (icon: Icons.devices_other, tooltip: 'Devices'),
  LoadStep.logPull => (icon: Icons.download, tooltip: 'Download'),
  LoadStep.logRead => (icon: Icons.receipt_long_outlined, tooltip: 'Reading'),
  LoadStep.replay => (icon: Icons.event_repeat, tooltip: 'Due'),
  LoadStep.save => (icon: Icons.save_outlined, tooltip: 'Save'),
  LoadStep.keptSessions => (icon: Icons.history, tooltip: 'History'),
  LoadStep.sessionPush => (icon: Icons.outbox_outlined, tooltip: 'Offline'),
  LoadStep.sessionList => (icon: Icons.list_alt, tooltip: 'Sessions'),
  LoadStep.sessionFlags => (icon: Icons.bookmark_outline, tooltip: 'Marks'),
  LoadStep.keptSession => (icon: Icons.article_outlined, tooltip: 'Session'),
  LoadStep.session => (icon: Icons.forum_outlined, tooltip: 'Transcript'),
  LoadStep.prepare => (icon: Icons.co_present, tooltip: 'Preparing'),
  LoadStep.send => (icon: Icons.send_outlined, tooltip: 'Send'),
  LoadStep.queue => (icon: Icons.schedule_send, tooltip: 'Waiting'),
  LoadStep.claim => (icon: Icons.inbox_outlined, tooltip: 'Taken'),
  LoadStep.think => (icon: Icons.psychology_outlined, tooltip: 'Thinking'),
  LoadStep.research => (icon: Icons.search, tooltip: 'Research'),
  LoadStep.images => (icon: Icons.image_search, tooltip: 'Pictures'),
  LoadStep.checkImages => (icon: Icons.fact_check_outlined, tooltip: 'Check'),
  LoadStep.publish => (icon: Icons.publish, tooltip: 'Publishing'),
  LoadStep.upload => (
    icon: Icons.add_photo_alternate_outlined,
    tooltip: 'Upload',
  ),
  LoadStep.ankiOpen => (icon: Icons.style_outlined, tooltip: 'Anki'),
  LoadStep.keptFocus => (icon: Icons.flag_outlined, tooltip: 'Project'),
  LoadStep.ankiCount => (icon: Icons.calculate_outlined, tooltip: 'Counting'),
};

/// The loader: rebuilds with every step of the track and once a second for
/// the time.
class StepBar extends StatefulWidget {
  /// Creates the loader of [track]. [spoken] is said instead of the step's
  /// own sentence while the request waits for the PC.
  const new(this.track, {this.spoken, super.key});

  /// The wait it shows.
  final LoadTrack track;

  /// The waiting step's sentence, when the screen has a better one.
  final String? spoken;

  /// The widest it gets: a bar over a whole PC window reads as a border.
  static const double maxWidth = 360;

  @override
  State<StepBar> createState() => _StepBarState();
}

class _StepBarState extends State<StepBar> {
  late final Timer _tick;

  void _redraw() => setState(() {});

  @override
  void initState() {
    super.initState();
    widget.track.addListener(_redraw);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _redraw());
  }

  @override
  void didUpdateWidget(StepBar old) {
    super.didUpdateWidget(old);
    if (identical(old.track, widget.track)) return;
    old.track.removeListener(_redraw);
    widget.track.addListener(_redraw);
  }

  @override
  void dispose() {
    widget.track.removeListener(_redraw);
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final step = track.step;
    if (step == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (:icon, :tooltip) = stepGlyph(step);
    final said = step == LoadStep.queue ? widget.spoken : null;
    final counts = theme.textTheme.titleSmall;
    final small = theme.textTheme.bodySmall;
    final elapsed = track.elapsed;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: StepBar.maxWidth),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.sm,
        children: [
          // Two groups that fall onto two lines when there is no room.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.sm,
                children: [
                  _named(
                    tooltip,
                    SpokenLabel(
                      semanticLabel: said ?? step.spoken,
                      liveRegion: true,
                      child: Icon(icon, color: scheme.primary),
                    ),
                  ),
                  Text(
                    _of(track.number, track.total),
                    style: counts,
                    semanticsLabel: 'Step ${track.number} of ${track.total}',
                  ),
                  if (track.of > 0)
                    Text(
                      _of(track.part, track.of),
                      style: small,
                      semanticsLabel:
                          '${track.part} of ${track.of} in this step',
                    ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.xs,
                children: [
                  _count(
                    Icons.stairs_outlined,
                    '${track.remaining}',
                    '${track.remaining} more after this one',
                    small,
                    tooltip: 'Remaining',
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  _count(
                    Icons.timer_outlined,
                    waitClock(elapsed),
                    'Waited ${_spokenWait(elapsed)}',
                    small,
                    tooltip: 'Waited',
                  ),
                ],
              ),
            ],
          ),
          ExcludeSemantics(
            child: Row(
              spacing: 2,
              children: [
                for (var i = 0; i < track.total; i++)
                  Expanded(
                    child: _Segment(
                      fill: track.fill(i),
                      runs: i == track.number - 1 && !track.isDone,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // A bare test harness has no ledger.
  String _of(int n, int total) =>
      Localizations.of<AppLocalizations>(
        context,
        AppLocalizations,
      )?.stepOf(n, total) ??
      '$n/$total';

  // Painted, not spoken: the label under it is.
  Widget _named(String tooltip, Widget child) => approvedTooltip(
    message: tooltip,
    excludeFromSemantics: true,
    child: child,
  );

  Widget _count(
    IconData icon,
    String value,
    String spoken,
    TextStyle? style, {
    required String tooltip,
  }) => _named(
    tooltip,
    Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs,
      children: [
        Icon(
          icon,
          size: AppSpacing.md,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        Text(value, style: style, semanticsLabel: spoken),
      ],
    ),
  );
}

/// A whole screen that only waits: the bar in the middle.
class StepScreen extends StatelessWidget {
  /// Creates the screen for [track].
  const new(this.track, {super.key});

  /// The wait it shows.
  final LoadTrack track;

  @override
  Widget build(BuildContext context) => Scaffold(body: StepCenter(track));
}

/// The bar in the middle of the room a screen has for its content.
class StepCenter extends StatelessWidget {
  /// Creates the loader for [track].
  const new(this.track, {super.key});

  /// The wait it shows.
  final LoadTrack track;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: StepBar(track),
    ),
  );
}

/// One step of the bar: full when done; the running one is tinted, and full
/// as far as its parts are.
class _Segment extends StatelessWidget {
  const new({required this.fill, required this.runs});

  final double fill;
  final bool runs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        height: 6,
        alignment: AlignmentDirectional.centerStart,
        color: runs
            ? scheme.primary.withValues(alpha: 0.4)
            : scheme.onSurface.withValues(alpha: 0.14),
        child: FractionallySizedBox(
          widthFactor: fill,
          heightFactor: 1,
          child: ColoredBox(color: scheme.primary),
        ),
      ),
    );
  }
}
