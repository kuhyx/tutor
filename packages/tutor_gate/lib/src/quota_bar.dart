/// The bar of the day: one piece for each minute of the quota.
library;

import 'dart:math';

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor_server/gate_window.dart';

/// Fills one piece for each minute that is learned. It says nothing to a
/// screen reader: the number beside it does.
class QuotaBar extends StatelessWidget {
  /// Shows [progress]; empty for null.
  const new({
    required this.progress,
    required this.width,
    required this.height,
    super.key,
  });

  /// The minutes of today.
  final GateProgress? progress;

  /// How wide it is.
  final double width;

  /// How tall it is.
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      size: Size(width, height),
      painter: switch (progress) {
        null => null,
        (:final minutes, :final quota, :final paid) => QuotaPainter(
          done: minutes,
          quota: quota,
          fill: paid
              ? theme.extension<AppStatusColors>()!.success
              : theme.colorScheme.primary,
          track: theme.colorScheme.outlineVariant,
        ),
      },
    );
  }
}

/// Draws [quota] pieces, [done] of them filled.
class QuotaPainter extends CustomPainter {
  /// Draws them in [fill] and [track].
  const new({
    required this.done,
    required this.quota,
    required this.fill,
    required this.track,
  });

  /// How many are filled.
  final int done;

  /// How many there are.
  final int quota;

  /// The colour of what is done.
  final Color fill;

  /// The colour of the rest.
  final Color track;

  /// The piece [minute] of a bar of this [size].
  Rect piece(int minute, Size size) {
    final gap = max(2, size.width ~/ (quota * 10)).toDouble();
    final wide = (size.width - gap * (quota - 1)) / quota;
    return Rect.fromLTWH(minute * (wide + gap), 0, wide, size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (var minute = 0; minute < quota; minute++) {
      canvas.drawRect(
        piece(minute, size),
        Paint()..color = minute < done ? fill : track,
      );
    }
  }

  @override
  bool shouldRepaint(QuotaPainter old) =>
      old.done != done ||
      old.quota != quota ||
      old.fill != fill ||
      old.track != track;
}
