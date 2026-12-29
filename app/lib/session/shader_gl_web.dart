/// The web half of `shader_gl.dart`: WebGL 1 on a canvas that is never put in
/// the page. The source is untrusted and goes to `shaderSource` only.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:tutor/session/shader_run.dart';
import 'package:web/web.dart' as web;

// coverage:ignore-start
typedef _GL = web.WebGLRenderingContext;

/// Compiles [source]; null when this browser has no WebGL. Throws a
/// [ShaderError] when it does not compile.
ShaderRun? openShader(String source) {
  final canvas = web.HTMLCanvasElement()
    ..width = kShaderPixels
    ..height = kShaderPixels;
  // No alpha: a shader that leaves it at 0 would show nothing.
  final gl = canvas.getContext(
    'webgl',
    web.WebGLContextAttributes(alpha: false, antialias: false, depth: false),
  ) as _GL?;
  if (gl == null) return null;
  final run = _WebRun(canvas, gl);
  try {
    run._build(source);
  } on ShaderError {
    run.dispose();
    rethrow;
  }
  return run;
}

class _WebRun implements ShaderRun {
  new(this._canvas, this._gl);

  final web.HTMLCanvasElement _canvas;
  final _GL _gl;
  web.WebGLUniformLocation? _time;
  web.WebGLUniformLocation? _mouse;

  @override
  bool get animated => _time != null;

  @override
  bool get draggable => _mouse != null;

  web.WebGLShader _compile(int kind, String source, {int added = 0}) {
    final shader = _gl.createShader(kind);
    if (shader == null) throw const ShaderError('No graphics context.');
    _gl
      ..shaderSource(shader, source)
      ..compileShader(shader);
    final ok = _gl.getShaderParameter(shader, _GL.COMPILE_STATUS);
    if (!ok.isA<JSBoolean>() || !(ok! as JSBoolean).toDart) {
      throw ShaderError(
        readableLog(_gl.getShaderInfoLog(shader), added: added),
      );
    }
    return shader;
  }

  void _build(String source) {
    _gl.getExtension('OES_standard_derivatives'); // fwidth, for smooth edges
    final (:code, :added) = runnable(source);
    final program = _gl.createProgram();
    if (program == null) throw const ShaderError('No graphics context.');
    _gl
      ..attachShader(program, _compile(_GL.VERTEX_SHADER, kVertexShader))
      ..attachShader(program, _compile(_GL.FRAGMENT_SHADER, code, added: added))
      ..bindAttribLocation(program, 0, 'p')
      ..linkProgram(program);
    final ok = _gl.getProgramParameter(program, _GL.LINK_STATUS);
    if (!ok.isA<JSBoolean>() || !(ok! as JSBoolean).toDart) {
      throw ShaderError(readableLog(_gl.getProgramInfoLog(program)));
    }
    const side = kShaderPixels;
    _gl
      ..useProgram(program)
      ..viewport(0, 0, side, side)
      ..bindBuffer(_GL.ARRAY_BUFFER, _gl.createBuffer())
      ..bufferData(
        _GL.ARRAY_BUFFER,
        Float32List.fromList(kTriangle).toJS,
        _GL.STATIC_DRAW,
      )
      ..enableVertexAttribArray(0)
      ..vertexAttribPointer(0, 2, _GL.FLOAT, false, 0, 0)
      ..uniform2f(_gl.getUniformLocation(program, 'u_resolution'), side, side);
    _time = _gl.getUniformLocation(program, 'u_time');
    _mouse = _gl.getUniformLocation(program, 'u_mouse');
  }

  @override
  Uint8List frame(double seconds, {double x = kMiddle, double y = kMiddle}) {
    const side = kShaderPixels;
    final pixels = Uint8List(side * side * 4).toJS;
    _gl
      ..uniform1f(_time, seconds)
      ..uniform2f(_mouse, x, y)
      ..drawArrays(_GL.TRIANGLES, 0, 3)
      ..readPixels(0, 0, side, side, _GL.RGBA, _GL.UNSIGNED_BYTE, pixels);
    // A shader too heavy for the graphics card costs it the context.
    if (_gl.isContextLost()) {
      throw const ShaderError(kStopped);
    }
    return topRowFirst(pixels.toDart, side);
  }

  @override
  void dispose() {
    (_gl.getExtension('WEBGL_lose_context') as web.WEBGL_lose_context?)
        ?.loseContext();
    _canvas
      ..width = 0
      ..height = 0;
  }
}
// coverage:ignore-end
