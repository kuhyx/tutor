/// A tutor's GLSL shader, drawn in the chat (DOCS-contract §8): one still
/// picture, a moving one when it uses `u_time`, one to drag on when it uses
/// `u_mouse`. What does not compile shows the compiler's words and the code;
/// without OpenGL, the code alone.
library;

import 'dart:math' show max, min;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/session/shader_gl.dart';
import 'package:tutor/session/shader_run.dart';
import 'package:tutor/ui/sql/data_grid.dart' show kMonoFamily;
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// One shader. A still one gives its GL context back after the frame, one
/// that moves or can be dragged when it scrolls away or the chat closes.
class ShaderView extends StatefulWidget {
  /// Creates the view; [maxHeight] caps the picture (dp).
  const new(
    this.shader, {
    this.maxHeight = side,
    this.open = openShader,
    super.key,
  });

  /// The shader.
  final Shd shader;

  /// The tallest the picture gets (dp).
  final double maxHeight;

  /// Compiles the source (tests pass their own).
  final ShaderRun? Function(String source) open;

  /// The picture's usual side (dp).
  static const side = 256.0;

  @override
  State<ShaderView> createState() => _ShaderViewState();
}

class _ShaderViewState extends State<ShaderView>
    with SingleTickerProviderStateMixin {
  // 30 frames a second are enough for a small picture.
  static const _frameUs = 33000;

  late final Ticker _ticker;
  ShaderRun? _run;
  ui.Image? _image;
  String? _error;
  bool _codeOnly = false;
  bool _decoding = false;
  int _nextUs = 0;
  bool _moving = false;
  // Where the pointer is, and whether the picture still has to follow it.
  double _x = kMiddle;
  double _y = kMiddle;
  bool _dragged = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate();
  }

  @override
  void didUpdateWidget(ShaderView old) {
    super.didUpdateWidget(old);
    if (old.shader.source == widget.shader.source) return;
    _release();
    _start();
    _animate();
  }

  @override
  void dispose() {
    _release();
    _ticker.dispose();
    _image?.dispose();
    super.dispose();
  }

  void _start() {
    _error = null;
    _x = _y = kMiddle;
    try {
      final run = _run = widget.open(widget.shader.source);
      _codeOnly = run == null;
      if (run == null) return;
      _show(run.frame(0));
      if (!run.animated && !run.draggable) _release();
    } on ShaderError catch (e) {
      _fail(e);
    }
  }

  void _animate() {
    final still = MediaQuery.disableAnimationsOf(context);
    _moving = !still && (_run?.animated ?? false);
    if (_moving) _wake();
  }

  void _wake() {
    if (_ticker.isActive) return;
    _nextUs = 0;
    _ticker.start();
  }

  // The next tick draws it, so that a fast drag of a heavy shader does not
  // hold up the app.
  void _drag(PointerEvent e, double side) {
    if (_run == null) return;
    double pixel(double dp) => (dp / side).clamp(0.0, 1.0) * kShaderPixels;
    _x = pixel(e.localPosition.dx);
    _y = kShaderPixels - pixel(e.localPosition.dy);
    _dragged = true;
    _wake();
  }

  void _tick(Duration at) {
    final run = _run;
    if (run == null || _decoding || at.inMicroseconds < _nextUs) return;
    if (!_moving && !_dragged) return _ticker.stop();
    _dragged = false;
    final seconds = _moving
        ? at.inMicroseconds / Duration.microsecondsPerSecond
        : 0.0;
    final spent = Stopwatch()..start();
    try {
      _show(run.frame(seconds, x: _x, y: _y));
    } on ShaderError catch (e) {
      setState(() => _fail(e));
    }
    // A heavy shader gets a quarter of the time, the app the rest.
    _nextUs = at.inMicroseconds + max(_frameUs, 4 * spent.elapsedMicroseconds);
  }

  void _fail(ShaderError e) {
    _error = e.log;
    _release();
  }

  // Also stops the clock: nothing is left to draw with.
  void _release() {
    _ticker.stop();
    _run?.dispose();
    _run = null;
  }

  void _show(Uint8List pixels) {
    _decoding = true;
    ui.decodeImageFromPixels(
      pixels,
      kShaderPixels,
      kShaderPixels,
      ui.PixelFormat.rgba8888,
      (image) {
        _decoding = false;
        if (!mounted) return image.dispose();
        setState(() {
          _image?.dispose();
          _image = image;
        });
      },
    );
  }

  Widget _picture() {
    final side = min(ShaderView.side, widget.maxHeight);
    final picture = SizedBox.square(
      dimension: side,
      child: RawImage(image: _image, fit: BoxFit.contain),
    );
    if (!(_run?.draggable ?? false)) return picture;
    return Listener(
      onPointerDown: (e) => _drag(e, side),
      onPointerMove: (e) => _drag(e, side),
      onPointerHover: (e) => _drag(e, side),
      // The drag is the picture's: the chat under it does not scroll.
      child: RawGestureDetector(
        gestures: {
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                EagerGestureRecognizer.new,
                (_) {},
              ),
        },
        child: picture,
      ),
    );
  }

  (IconData, {String spoken}) get _kind {
    if (_codeOnly) {
      return (Icons.code, spoken: 'code of a shader, not drawn on this device');
    }
    return _run?.draggable ?? false
        ? (Icons.touch_app, spoken: 'drawn by a shader you can drag on')
        : (Icons.gradient, spoken: 'drawn by a shader');
  }

  @override
  Widget build(BuildContext context) {
    final (icon, :spoken) = _kind;
    final caption = Theme.of(context).textTheme.bodySmall;
    final code = caption?.copyWith(
      fontFamily: kMonoFamily,
      fontFamilyFallback: const ['monospace'],
    );
    final scheme = Theme.of(context).colorScheme;
    final error = _error;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (error != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SpokenLabel(
                  semanticLabel: 'The shader does not run.',
                  child: Icon(
                    Icons.error_outline,
                    size: AppTextSize.body,
                    color: scheme.error,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: ContentText(
                    error,
                    style: code?.copyWith(color: scheme.error),
                    math: false,
                  ),
                ),
              ],
            ),
          if (error != null || _codeOnly)
            Container(
              color: scheme.onSurface.withValues(alpha: 0.08),
              margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: ContentText(
                widget.shader.source,
                style: code,
                math: false,
              ),
            )
          else
            Semantics(
              image: true,
              label: widget.shader.title,
              child: _picture(),
            ),
          Row(
            children: [
              SpokenLabel(
                semanticLabel: spoken,
                child: Icon(icon, size: AppTextSize.label),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: ContentText(widget.shader.title, style: caption)),
            ],
          ),
        ],
      ),
    );
  }
}
