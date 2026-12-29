/// A tutor's GLSL shader, drawn in the chat (DOCS-contract §8): one still
/// picture, or a moving one when it uses `u_time`. What does not compile
/// shows the compiler's words and the code; without OpenGL, the code alone.
library;

import 'dart:math' show max, min;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/session/shader_gl.dart';
import 'package:tutor/session/shader_run.dart';
import 'package:tutor/ui/sql/data_grid.dart' show kMonoFamily;
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// One shader. A still one gives its GL context back after the frame, a
/// moving one when it scrolls away or the chat closes.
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
    try {
      final run = _run = widget.open(widget.shader.source);
      _codeOnly = run == null;
      if (run == null) return;
      _show(run.frame(0));
      if (!run.animated) _release();
    } on ShaderError catch (e) {
      _fail(e);
    }
  }

  void _animate() {
    final still = _run == null || MediaQuery.disableAnimationsOf(context);
    if (still) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _nextUs = 0;
      _ticker.start();
    }
  }

  void _tick(Duration at) {
    final run = _run;
    if (run == null || _decoding || at.inMicroseconds < _nextUs) return;
    final spent = Stopwatch()..start();
    try {
      _show(run.frame(at.inMicroseconds / Duration.microsecondsPerSecond));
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

  @override
  Widget build(BuildContext context) {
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
              child: SizedBox.square(
                dimension: min(ShaderView.side, widget.maxHeight),
                child: RawImage(image: _image, fit: BoxFit.contain),
              ),
            ),
          Row(
            children: [
              SpokenLabel(
                semanticLabel: _codeOnly
                    ? 'code of a shader, not drawn on this device'
                    : 'drawn by a shader',
                child: Icon(
                  _codeOnly ? Icons.code : Icons.gradient,
                  size: AppTextSize.label,
                ),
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
