/// Running a tutor's fragment shader: what the web half and the phone half of
/// `shader_gl.dart` share, and the text put before the source.
library;

import 'dart:typed_data';

/// Pixels per side of the canvas. Fixed here: a message cannot ask for more.
const kShaderPixels = 256;

/// The middle of the canvas on either axis: where `u_mouse` starts.
const double kMiddle = kShaderPixels / 2;

/// The vertex shader: [kTriangle] as it is.
const kVertexShader =
    'attribute vec2 p; void main() { gl_Position = vec4(p, 0, 1); }';

/// One triangle over the whole canvas.
const kTriangle = <double>[-1, -1, 3, -1, -1, 3];

/// What a shader too heavy for the graphics card says.
const kStopped = 'The graphics card stopped this shader.';

/// A compiled shader on its own small canvas.
abstract interface class ShaderRun {
  /// Whether the shader uses `u_time`, so that a later frame differs.
  bool get animated;

  /// Whether the shader uses `u_mouse`, so that a drag on it changes it.
  bool get draggable;

  /// The picture at [seconds] with the pointer at ([x], [y]), in pixels from
  /// the bottom left like `gl_FragCoord`: RGBA rows, the top one first. Throws
  /// a [ShaderError] when the graphics driver gave up on the shader.
  Uint8List frame(double seconds, {double x = kMiddle, double y = kMiddle});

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
final RegExp _notNewline = RegExp(r'[^\n]');
final RegExp _version = RegExp(r'^\s*#version\s+100\b[^\n]*');
final RegExp _extension = RegExp(
  r'^[ \t]*#[ \t]*extension\b[^\n]*',
  multiLine: true,
);
final RegExp _lowPrecision = RegExp(r'\b(mediump|lowp)\b');
final RegExp _openLoop = RegExp(r'\b(while|do)\b|\bfor\s*\([^;)]*;\s*;');

// Each driver names a place its own way: ANGLE `ERROR: 0:4:`, the phone's Mali
// `0:4: L0002:`, Mesa `0:4(12): error:`.
final RegExp _place = RegExp(
  r'^(?:(?:ERROR|WARNING): )?\d+:(\d+)(?:\(\d+\))?:(?: [A-Z]\d{4}:)?',
  multiLine: true,
);

// Blanks, not nothing: what is left keeps its line.
String _uncommented(String source) => source.replaceAllMapped(
  _comment,
  (m) => m[0]!.replaceAll(_notNewline, ' '),
);

bool _declares(String code, String name) =>
    RegExp('\\buniform\\b[^;]*\\b$name\\b').hasMatch(code);

/// [source] as the compiler gets it, and how many lines were `added` before
/// it: its `#extension` lines, which a phone's driver takes at the very top
/// only, then the precision and the uniforms it does not declare itself.
///
/// All floats are `highp`: a PC computes `mediump` with 32 bits anyway, but a
/// phone with 16, which turns the usual `fract(sin(x) * 43758.5)` noise black.
({String code, int added}) runnable(String source) {
  final code = _uncommented(source);
  final extensions = [for (final m in _extension.allMatches(code)) m[0]!];
  final header = [
    'precision highp float;',
    if (!_declares(code, 'u_resolution')) 'uniform vec2 u_resolution;',
    if (!_declares(code, 'u_time')) 'uniform float u_time;',
    if (!_declares(code, 'u_mouse')) 'uniform vec2 u_mouse;',
  ].join(' ');
  final body = source
      // GLSL wants #version first; 100 is what WebGL 1 takes anyway.
      .replaceFirst(_version, '')
      .replaceAll(_extension, '')
      .replaceAll(_lowPrecision, 'highp');
  return (
    code: [...extensions, header, body].join('\n'),
    added: extensions.length + 1,
  );
}

/// The complaint about a loop in [source] that may never end, null without
/// one. WebGL refuses `while` itself; a phone's driver takes it and hangs.
String? openLoop(String source) {
  final code = _uncommented(source);
  final m = _openLoop.firstMatch(code);
  if (m == null) return null;
  final line = '\n'.allMatches(code.substring(0, m.start)).length + 1;
  return "Line $line: '${m[1] ?? 'for'}' : This type of loop is not allowed";
}

/// The compiler's [log] for people: `ERROR: 0:4:` counts the lines [runnable]
/// [added], `Line 3:` does not.
String readableLog(String? log, {int added = 1}) {
  final text = (log ?? '')
      .replaceAll('\u0000', '')
      .replaceAllMapped(_place, (m) => 'Line ${int.parse(m[1]!) - added}:')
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
