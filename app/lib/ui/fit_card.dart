/// One review card on one phone page: a card taller than the room it gets
/// (a larger Display size, a big system font, a small screen) has its text
/// shrunk, never below [kMinCardScale] of the default; past that it scrolls
/// inside itself. Never paged (kuhy, 2026-12-10). A drawing on the card never
/// shrinks the text: its picture gets the height the text leaves.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:tutor/ui/card_drawing.dart';
import 'package:tutor/ui/session/figure_view.dart';

/// The smallest text scale a card shrinks to, relative to the default.
const double kMinCardScale = 0.8;

/// Scale steps closer than this end the search.
const double _kStep = 0.02;

/// [child] at the largest text scale (1 down to [kMinCardScale] of the
/// ambient one) at which it fits the height it is given, else scrolling.
class FitCard extends StatefulWidget {
  /// Creates the fit; a new [fitKey] (another card, its answer side)
  /// starts the search again at the default size.
  const new({required this.fitKey, required this.child, super.key});

  /// What is shown; equal keys keep the found scale.
  final Object fitKey;

  /// The card.
  final Widget child;

  @override
  State<FitCard> createState() => FitCardState();
}

/// The search state; [scale] is the factor in use (tests read it).
class FitCardState extends State<FitCard> {
  Object? _for;
  Object? _shown; // the [FitCard.fitKey] of [_for]
  double _f = 1;
  bool _enlarged = false;
  double? _fits; // largest factor known to fit
  double? _over; // smallest factor known not to fit
  bool _done = false;
  bool _scheduled = false;
  bool _sized = false; // the text's scale is found
  double _natural = 0;
  double _room = 0;
  double _cap = FigureView.tallest; // of the drawing's picture
  double _drawing = 0; // the drawing's height, its title and sliders with it
  double _picture = 0;

  /// The text scale factor on top of the ambient one.
  double get scale => _f;

  /// The search is over: the card is painted, whatever its height.
  bool get settled => _done;

  void _reset(Object key) {
    // The same card in another room may not lay its drawing out again.
    if (_shown != widget.fitKey) _drawing = 0;
    _shown = widget.fitKey;
    _for = key;
    _f = 1;
    _fits = null;
    _over = null;
    _done = false;
    _sized = false;
    _cap = FigureView.tallest;
  }

  void _laid(double height, double picture) {
    _drawing = height;
    _picture = picture;
  }

  // The probe's layout: the card's natural height at the current factor.
  void _measured(double natural) {
    _natural = natural;
    if (_done || _scheduled) return;
    // The usual case: it fits at once, no second frame.
    if (_f == 1 && natural <= _room + 0.5) {
      _done = true;
      return;
    }
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && !_done) setState(_step);
    });
  }

  void _step() {
    // Text the user enlarged is never shrunk back (WCAG 1.4.4): it scrolls.
    if (_enlarged) _sized = true;
    if (!_sized) _sizeText();
    if (_sized) _sizeDrawing();
  }

  // The picture gives up what the page lacks, down to [kMinDrawing].
  void _sizeDrawing() {
    final lacks = _natural - _room;
    if (_drawing == 0 || lacks <= 0.5 || _picture <= kMinDrawing) {
      _done = true;
    } else {
      _cap = math.max(kMinDrawing, _picture - lacks);
    }
  }

  // One step of the bisection between the default and the floor.
  void _sizeText() {
    if (_natural - _drawing <= _room + 0.5) {
      _fits = _f;
    } else {
      _over = _f;
    }
    final fits = _fits;
    final over = _over;
    if (over == null) {
      _sized = true; // the text fits at the default: the drawing is too tall
    } else if (fits == null) {
      if (over <= kMinCardScale) {
        _sized = true; // too tall even at the floor: it scrolls
      } else {
        _f = kMinCardScale;
      }
    } else if (over - fits <= _kStep) {
      _f = fits;
      _sized = true;
    } else {
      _f = (fits + over) / 2;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final mq = MediaQuery.of(context);
      final key = (widget.fitKey, box.maxWidth, box.maxHeight, mq.textScaler);
      if (key != _for) _reset(key);
      _room = box.maxHeight;
      final base = mq.textScaler;
      _enlarged = base.scale(16) > 16;
      // Linear below the default: a nonlinear system scale, flattened at
      // the body size, then shrunk.
      final scaler = _f == 1
          ? base
          : TextScaler.linear(base.scale(16) / 16 * _f);
      return MediaQuery(
        data: mq.copyWith(textScaler: scaler),
        child: SingleChildScrollView(
          key: ValueKey(widget.fitKey),
          child: _Probe(
            room: box.maxHeight,
            hide: !_done,
            onLayout: _measured,
            child: DrawingRoom(cap: _cap, onLaid: _laid, child: widget.child),
          ),
        ),
      );
    },
  );
}

/// Reports its child's height; paints nothing while that overflows [room]
/// and the search is still running ([hide]), so no oversized frame flashes.
class _Probe extends SingleChildRenderObjectWidget {
  const new({
    required this.room,
    required this.hide,
    required this.onLayout,
    super.child,
  });

  final double room;
  final bool hide;
  final ValueChanged<double> onLayout;

  @override
  _RenderProbe createRenderObject(BuildContext context) =>
      _RenderProbe(room: room, hide: hide, onLayout: onLayout);

  @override
  void updateRenderObject(BuildContext context, _RenderProbe r) => r
    ..room = room
    ..hide = hide
    ..onLayout = onLayout;
}

class _RenderProbe extends RenderProxyBox {
  new({required this._room, required this._hide, required this.onLayout});

  double _room;
  bool _hide;

  /// Told the height after each layout.
  ValueChanged<double> onLayout;

  /// The height it is shown in.
  double get room => _room;
  set room(double v) {
    if (v == _room) return;
    _room = v;
    markNeedsLayout(); // reports the height again for the new room
  }

  /// Paints nothing while it overflows [room].
  bool get hide => _hide;
  set hide(bool v) {
    if (v == _hide) return;
    _hide = v;
    markNeedsPaint();
  }

  bool get _hidden => _hide && size.height > _room + 0.5;

  @override
  void performLayout() {
    super.performLayout();
    onLayout(size.height);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hidden) super.paint(context, offset);
  }
}
