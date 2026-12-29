/// The drawing of a card, and the room it gets on a phone page: what the
/// text leaves (`fit_card.dart`).
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:tutor/model/card_visual.dart';
import 'package:tutor/ui/session/figure_view.dart';
import 'package:tutor/ui/session/shader_view.dart';

/// The lowest a picture gets before the card scrolls instead (dp).
const double kMinDrawing = 140;

/// Told what a drawing takes: its [height], and its [picture]'s share of it
/// (the rest is its title and sliders).
typedef DrawingLaid = void Function(double height, double picture);

/// The page's room for a card's drawing, set by `FitCard`.
class DrawingRoom extends InheritedWidget {
  /// Creates the room.
  const new({
    required this.cap,
    required this.onLaid,
    required super.child,
    super.key,
  });

  /// The tallest its picture may be (dp).
  final double cap;

  /// Told after each layout of the drawing.
  final DrawingLaid onLaid;

  @override
  bool updateShouldNotify(DrawingRoom old) => cap != old.cap;
}

/// One card's drawing.
class CardDrawing extends StatelessWidget {
  /// Creates the drawing.
  const new(this.visual, {super.key});

  /// The drawing.
  final CardVisual visual;

  @override
  Widget build(BuildContext context) {
    final room = context.dependOnInheritedWidgetOfExactType<DrawingRoom>();
    return LayoutBuilder(
      builder: (context, box) {
        final cap = room?.cap ?? FigureView.tallest;
        final figure = visual.figure;
        final (drawing, picture) = figure != null
            ? (
                FigureView(figure, maxHeight: cap),
                FigureView.pictureHeight(figure, box.maxWidth, cap),
              )
            : (
                ShaderView(visual.shader!, maxHeight: cap),
                math.min(ShaderView.side, cap),
              );
        return _Laid(
          onLaid: (height) => room?.onLaid(height, picture),
          child: drawing,
        );
      },
    );
  }
}

class _Laid extends SingleChildRenderObjectWidget {
  const new({required this.onLaid, super.child});

  final ValueChanged<double> onLaid;

  @override
  _RenderLaid createRenderObject(BuildContext context) => _RenderLaid(onLaid);

  @override
  void updateRenderObject(BuildContext context, _RenderLaid r) => r
    ..onLaid = onLaid
    // A new cap may leave the height as it is (a shader shown as its code):
    // the page still has to hear that the cap was tried.
    ..markNeedsLayout();
}

class _RenderLaid extends RenderProxyBox {
  new(this.onLaid);

  ValueChanged<double> onLaid;

  @override
  void performLayout() {
    super.performLayout();
    onLaid(size.height);
  }
}
