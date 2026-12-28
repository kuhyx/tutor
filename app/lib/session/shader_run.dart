/// Running a tutor's fragment shader: what the web and the other half of
/// `shader_gl.dart` share, and the text put before the source.
library;

import 'dart:typed_data';

/// Pixels per side of the canvas. Fixed here: a message cannot ask for more.
const kShaderPixels = 256;

/// A compiled shader on its own small canvas.
abstract interface class ShaderRun {
  /// Whether the shader uses `u_time`, so that a later frame differs.
  bool get animated;

  /// The picture at [seconds]: RGBA rows, the top one first. Throws a
  /// [ShaderError] when the graphics driver gave up on the shader.
  Uint8List frame(double seconds);

  /// Frees the canvas and its GL context.
  void dispose();
}

/// Why a shader is not drawn.
class ShaderError implements Exception {
  /// Creates the error.
  const new(this.log);

  /// The compiler's words, with the line numbers of the tutor's source.
  final String log;

  @override
  String toString() => 'ShaderError: $log';
}

final RegExp _comment = RegExp(r'//[^\n]*|/\*[\s\S]*?\*/');
final RegExp _version = RegExp(r'^\s*#version\s+100\b[^\n]*');
final RegExp _place = RegExp(r'\b(ERROR|WARNING): \d+:(\d+):');

bool _declares(String code, String name) =>
    RegExp('\\buniform\\b[^;]*\\b$name\\b').hasMatch(code);

/// [source] as the compiler gets it. One line goes before it: the precision,
/// and the uniforms it does not declare itself.
String runnable(String source) {
  final code = source.replaceAll(_comment, ' ');
  final uniforms = [
    if (!_declares(code, 'u_resolution')) 'uniform vec2 u_resolution;',
    if (!_declares(code, 'u_time')) 'uniform float u_time;',
  ];
  // GLSL wants #version first; 100 is what WebGL 1 takes anyway.
  final body = source.replaceFirst(_version, '');
  return '${['precision mediump float;', ...uniforms].join(' ')}\n$body';
}

/// The compiler's [log] for people: `ERROR: 0:4:` counts the line [runnable]
/// added, `Line 3:` does not.
String readableLog(String? log) {
  final text = (log ?? '')
      .replaceAll('\u0000', '')
      .replaceAllMapped(_place, (m) => 'Line ${int.parse(m[2]!) - 1}:')
      .trim();
  return text.isEmpty ? 'The shader does not compile.' : text;
}

/// GL's rows start at the bottom, a picture's at the top.
Uint8List topRowFirst(Uint8List pixels, int width) {
  final stride = width * 4;
  final out = Uint8List(pixels.length);
  for (var at = 0; at < pixels.length; at += stride) {
    out.setRange(at, at + stride, pixels, pixels.length - stride - at);
  }
  return out;
}
