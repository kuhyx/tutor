/// One review card on one phone page: a card taller than the room it gets
/// (a larger Display size, a big system font, a small screen) has its text
/// shrunk, never below [kMinCardScale] of the default; past that it scrolls
/// inside itself. Never paged (kuhy, 2026-12-10).
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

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
  double _f = 1;
  double? _fits; // largest factor known to fit
  double? _over; // smallest factor known not to fit
  bool _done = false;
  bool _scheduled = false;
  double _natural = 0;
  double _room = 0;

  /// The text scale factor on top of the ambient one.
  double get scale => _f;

  void _reset(Object key) {
    _for = key;
    _f = 1;
    _fits = null;
    _over = null;
    _done = false;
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

  // One step of the bisection between the default and the floor.
  void _step() {
    if (_natural <= _room + 0.5) {
      _fits = _f;
    } else {
      _over = _f;
    }
    final fits = _fits;
    final over = _over!; // the default fits without a step
    if (fits == null) {
      if (over <= kMinCardScale) {
        _done = true; // too tall even at the floor: it scrolls
      } else {
        _f = kMinCardScale;
      }
    } else if (over - fits <= _kStep) {
      _f = fits;
      _done = true;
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
            child: widget.child,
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
