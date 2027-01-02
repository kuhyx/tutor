/// The lock on one monitor, and the strip that stays while the tutor is open.
/// Only numbers and icons: a lock has no words.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor_gate/src/quota_bar.dart';
import 'package:tutor_gate/src/tutor_lock.dart';

const double _barHeight = 36;
const _stripBar = Size(240, 16);

/// Ends the evening; only the lock of the evening has it.
Widget _endButton(TutorLock lock) => OutlinedButton(
  onPressed: () => unawaited(lock.endEvening()),
  child: const Icon(Icons.close, semanticLabel: 'End the evening'),
);

/// All that one monitor shows.
class GateScreen extends StatelessWidget {
  /// Draws [lock] on the monitor [at].
  const new({required this.lock, required this.at, super.key});

  /// What all monitors share.
  final TutorLock lock;

  /// The monitor.
  final GateSurface at;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => ListenableBuilder(
      listenable: Listenable.merge([lock, lock.window]),
      builder: (context, _) => Center(child: _column(context, room.maxWidth)),
    ),
  );

  Widget _column(BuildContext context, double width) {
    final theme = at.theme;
    final colors = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: theme.xl,
      children: [
        if (lock.progress case (:final minutes, :final quota, paid: _))
          Text(
            '$minutes/$quota',
            semanticsLabel: '$minutes of $quota minutes',
            style: theme.display(colors.colorScheme.onSurface, bold: true),
          ),
        QuotaBar(progress: lock.progress, width: width / 2, height: _barHeight),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: theme.lg,
          children: [
            FilledButton(
              onPressed: () => unawaited(lock.openTutor()),
              child: const Icon(
                Icons.open_in_new,
                semanticLabel: 'Open the tutor',
              ),
            ),
            if (!lock.isDay) _endButton(lock),
          ],
        ),
        // It has its place from the start, so the buttons never move.
        SizedBox.square(
          dimension: theme.xl,
          child: lock.window.failed
              ? Icon(
                  Icons.warning_amber,
                  size: theme.xl,
                  color: colors.extension<AppStatusColors>()!.warning,
                  semanticLabel: 'Something failed',
                )
              : null,
        ),
      ],
    );
  }
}

/// One row: the bar, back to the lock, and the end of the evening.
StripContent tutorStrip(TutorLock lock) => StripContent.drawn((
  size: (theme) => Size(
    _stripBar.width +
        AppButtonSize.touch +
        3 * theme.md +
        (lock.isDay ? 0 : AppButtonSize.touch + theme.md),
    AppButtonSize.touch + 2 * theme.xs,
  ),
  build: (context, theme) => ListenableBuilder(
    listenable: lock,
    builder: (context, _) => Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: theme.md,
        children: [
          QuotaBar(
            progress: lock.progress,
            width: _stripBar.width,
            height: _stripBar.height,
          ),
          FilledButton(
            onPressed: () => unawaited(lock.back()),
            child: const Icon(Icons.undo, semanticLabel: 'Back to the lock'),
          ),
          if (!lock.isDay) _endButton(lock),
        ],
      ),
    ),
  ),
));
