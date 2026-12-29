/// A tutor's shader on the system's own OpenGL ES 2, in an off-screen surface:
/// the picture the web build gets from WebGL. The source is untrusted and goes
/// to `glShaderSource` only.
library;

import 'dart:convert' show utf8;
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tutor/session/shader_gles_api.dart';
import 'package:tutor/session/shader_run.dart';

const _eglNone = 0x3038;
const List<int> _config = [
  0x3033, 0x0001, // EGL_SURFACE_TYPE: EGL_PBUFFER_BIT
  0x3040, 0x0004, // EGL_RENDERABLE_TYPE: EGL_OPENGL_ES2_BIT
  0x3024, 8, 0x3023, 8, 0x3022, 8, // EGL_RED_SIZE, GREEN, BLUE
  _eglNone,
];
// A context needs a surface; the picture goes to a texture, see `_canvas`.
const List<int> _surface = [0x3057, 1, 0x3056, 1, _eglNone];
const List<int> _context = [0x3098, 2, _eglNone]; // EGL_CONTEXT_CLIENT_VERSION
const _eglDraw = 0x3059;
const _eglRead = 0x305A;

const _vertexShader = 0x8B31;
const _fragmentShader = 0x8B30;
const _compileStatus = 0x8B81;
const _linkStatus = 0x8B82;
const _float = 0x1406;
const _triangles = 0x0004;
const _texture2d = 0x0DE1;
const _framebuffer = 0x8D40;
const _color = 0x8CE0; // GL_COLOR_ATTACHMENT0
const _rgba = 0x1908;
const _unsignedByte = 0x1401;
const _logBytes = 4096;
const int _bytes = kShaderPixels * kShaderPixels * 4;

/// Compiles [source] with the libraries named [egl] and [gles]; null when this
/// device does not have them or gives no context. Throws a [ShaderError] when
/// the source does not compile.
ShaderRun? openGles(
  String source, {
  required String egl,
  required String gles,
}) {
  final loop = openLoop(source);
  if (loop != null) throw ShaderError(loop);
  final Egl e;
  final Gles gl;
  try {
    e = Egl(DynamicLibrary.open(egl));
    gl = Gles(DynamicLibrary.open(gles));
    // What `DynamicLibrary` throws for a library or a call that is not there.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
  return openOn(source, e, gl);
}

/// [openGles] on the calls of [egl] and [gl]; null when they give no context.
@visibleForTesting
ShaderRun? openOn(String source, Egl egl, Gles gl) {
  final run = _GlesRun(egl, gl);
  try {
    if (!run._open()) {
      run.dispose();
      return null;
    }
    run._build(source);
  } on ShaderError {
    run.dispose();
    rethrow;
  }
  return run;
}

class _GlesRun implements ShaderRun {
  new(this._egl, this._gl);

  final Egl _egl;
  final Gles _gl;
  // The triangle and the pixels: GL reads and writes them on every frame.
  final Arena _memory = Arena();
  late final Pointer<Uint8> _pixels = _memory<Uint8>(_bytes);
  Ptr _display = nullptr;
  Ptr _target = nullptr;
  Ptr _glContext = nullptr;
  int _time = -1;
  int _mouse = -1;
  bool _gone = false;

  @override
  bool get animated => _time >= 0;

  @override
  bool get draggable => _mouse >= 0;

  Ints _ints(Arena a, List<int> values) =>
      a<Int32>(values.length)..asTypedList(values.length).setAll(0, values);

  bool _open() => using((a) {
    _display = _egl.getDisplay(nullptr);
    if (_display == nullptr) return false;
    if (_egl.initialize(_display, nullptr, nullptr) == 0) return false;
    final config = a<Ptr>()..value = nullptr;
    final found = a<Int32>()..value = 0;
    _egl.chooseConfig(_display, _ints(a, _config), config, 1, found);
    if (found.value == 0) return false;
    _target = _egl.createSurface(_display, config.value, _ints(a, _surface));
    _glContext = _egl.createContext(
      _display,
      config.value,
      nullptr,
      _ints(a, _context),
    );
    return _target != nullptr && _glContext != nullptr;
  });

  // Flutter may have a context of its own on this thread: it gets it back.
  T _current<T>(T Function() draw) {
    final context = _egl.currentContext();
    final display = context == nullptr ? _display : _egl.currentDisplay();
    final onto = _egl.currentSurface(_eglDraw);
    final from = _egl.currentSurface(_eglRead);
    if (_gone ||
        _egl.makeCurrent(_display, _target, _target, _glContext) == 0) {
      throw const ShaderError(kStopped);
    }
    try {
      return draw();
    } finally {
      _egl.makeCurrent(display, onto, from, context);
    }
  }

  String _log(
    Arena a,
    void Function(int, int, Ints, Pointer<Utf8>) read,
    int of,
  ) {
    final length = a<Int32>()..value = 0;
    final text = a<Uint8>(_logBytes);
    read(of, _logBytes, length, text.cast());
    return utf8.decode(text.asTypedList(length.value), allowMalformed: true);
  }

  int _compile(Arena a, int kind, String source, {int added = 0}) {
    final shader = _gl.createShader(kind);
    final text = a<Pointer<Utf8>>()..value = source.toNativeUtf8(allocator: a);
    final ok = a<Int32>()..value = 0;
    _gl
      ..shaderSource(shader, 1, text, nullptr)
      ..compileShader(shader)
      ..getShader(shader, _compileStatus, ok);
    if (ok.value == 0) {
      throw ShaderError(
        readableLog(_log(a, _gl.shaderLog, shader), added: added),
      );
    }
    return shader;
  }

  // The texture the picture is drawn into, 8 bits a colour. A surface may have
  // 10 (the Pixel 6a's Mali): copying 256 x 256 of those out took it 40-60 ms,
  // from a texture 4-6 ms. The context takes both with it when it goes.
  void _canvas(Arena a) {
    const side = kShaderPixels;
    final texture = a<Int32>();
    final frame = a<Int32>();
    _gl
      ..newTextures(1, texture)
      ..bindTexture(_texture2d, texture.value)
      ..sizeTexture(
        _texture2d,
        0,
        _rgba,
        side,
        side,
        0,
        _rgba,
        _unsignedByte,
        nullptr,
      )
      ..newFramebuffers(1, frame)
      ..bindFramebuffer(_framebuffer, frame.value)
      ..drawInto(_framebuffer, _color, _texture2d, texture.value, 0)
      ..viewport(0, 0, side, side);
  }

  void _build(String source) => _current(
    () => using((a) {
      _canvas(a);
      final (:code, :added) = runnable(source);
      final program = _gl.createProgram();
      final ok = a<Int32>()..value = 0;
      _gl
        ..attachShader(program, _compile(a, _vertexShader, kVertexShader))
        ..attachShader(
          program,
          _compile(a, _fragmentShader, code, added: added),
        )
        ..linkProgram(program)
        ..getProgram(program, _linkStatus, ok);
      if (ok.value == 0) {
        throw ShaderError(
          readableLog(_log(a, _gl.programLog, program), added: added),
        );
      }
      const side = kShaderPixels * 1.0;
      final corners = _memory<Float>(kTriangle.length)
        ..asTypedList(kTriangle.length).setAll(0, kTriangle);
      int named(String name) =>
          _gl.uniform(program, name.toNativeUtf8(allocator: a));
      final p = _gl.attribute(program, 'p'.toNativeUtf8(allocator: a));
      _gl
        ..useProgram(program)
        ..enableAttribute(p)
        ..attributePointer(p, 2, _float, 0, 0, corners)
        ..uniform2f(named('u_resolution'), side, side);
      _time = named('u_time');
      _mouse = named('u_mouse');
    }),
  );

  @override
  Uint8List frame(double seconds, {double x = kMiddle, double y = kMiddle}) =>
      _current(() {
        _gl
          ..uniform1f(_time, seconds)
          ..uniform2f(_mouse, x, y)
          ..drawArrays(_triangles, 0, 3)
          ..readPixels(
            0,
            0,
            kShaderPixels,
            kShaderPixels,
            _rgba,
            _unsignedByte,
            _pixels,
          );
        // A shader too heavy for the graphics card costs it the context.
        if (_gl.getError() != 0) throw const ShaderError(kStopped);
        final rgba = _pixels.asTypedList(_bytes);
        // No alpha: a shader that leaves it at 0 would show nothing.
        for (var i = 3; i < _bytes; i += 4) {
          rgba[i] = 255;
        }
        return topRowFirst(rgba, kShaderPixels);
      });

  @override
  void dispose() {
    if (_gone) return;
    _gone = true;
    // The display stays: it is the one Flutter itself draws on.
    if (_target != nullptr) _egl.destroySurface(_display, _target);
    if (_glContext != nullptr) _egl.destroyContext(_display, _glContext);
    _memory.releaseAll();
  }
}
