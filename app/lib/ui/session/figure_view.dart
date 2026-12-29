/// A tutor's figure in the chat or on a card (DOCS-contract §8): a graph, a
/// chart or a geometric drawing, with a slider for each value to play with.
library;

import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/figure.dart';
import 'package:tutor/ui/session/figure_painter.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// One figure.
class FigureView extends StatefulWidget {
  /// Creates the view; [maxHeight] caps the drawing (dp), not the sliders.
  const new(this.figure, {this.maxHeight = tallest, super.key});

  /// The figure.
  final Fig figure;

  /// The tallest the drawing gets (dp).
  final double maxHeight;

  /// The usual cap (dp).
  static const tallest = 320.0;

  /// The widest a drawing gets (dp).
  static const widest = 460.0;

  /// The height (dp) of the drawing of [f] in [width], at most [cap].
  static double pictureHeight(Fig f, double width, double cap) {
    final ((left, right), (bottom, top)) = (f.x, f.y);
    final ratio = f.equal
        ? ((top - bottom) / (right - left)).clamp(0.4, 1.0)
        : 0.62;
    return math.min(math.min(width, widest) * ratio, cap);
  }

  @override
  State<FigureView> createState() => _FigureViewState();
}

class _FigureViewState extends State<FigureView> {
  // What the learner dragged; the rest stands where the tutor put it.
  final Map<String, double> _dragged = {};

  double _value(FigParam p) =>
      (_dragged[p.name] ?? p.value).clamp(p.min, p.max);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final figure = widget.figure;
    final caption = theme.textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FigureView.widest),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, box) => Semantics(
                image: true,
                label: figure.title,
                child: AppWell(
                  child: SizedBox(
                    width: box.maxWidth,
                    height: FigureView.pictureHeight(
                      figure,
                      box.maxWidth,
                      widget.maxHeight,
                    ),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: FigurePainter(
                          figure: figure,
                          env: {
                            for (final p in figure.params) p.name: _value(p),
                          },
                          ink: theme.colorScheme.onSurface,
                          ground: theme.colorScheme.surfaceContainerHighest,
                          dark: theme.brightness == Brightness.dark,
                          font: caption,
                          scaler: MediaQuery.textScalerOf(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            for (final p in figure.params) _slider(p, caption),
            Row(
              children: [
                SpokenLabel(
                  semanticLabel: figure.params.isEmpty
                      ? 'a drawing'
                      : 'a drawing you can change',
                  child: Icon(
                    figure.params.isEmpty ? Icons.show_chart : Icons.tune,
                    size: AppTextSize.label,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(child: ContentText(figure.title, style: caption)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(FigParam p, TextStyle? style) {
    final value = _value(p);
    final digits = figureDigits((p.max - p.min) / 100);
    String shown(double v) => '${p.label} = ${v.toStringAsFixed(digits)}';
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: ContentText(shown(value), style: style, math: false),
        ),
        Expanded(
          flex: 5,
          child: Slider(
            min: p.min,
            max: p.max,
            value: value,
            semanticFormatterCallback: shown,
            onChanged: (v) => setState(() => _dragged[p.name] = v),
          ),
        ),
      ],
    );
  }
}
