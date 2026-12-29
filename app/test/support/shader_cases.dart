import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_run.dart';

const _st = 'vec2 st = gl_FragCoord.xy / u_resolution;';

/// What a shader draws and says, on whichever OpenGL [openShader] has: WebGL
/// (`test/web_only/shader_gl_test.dart`) or a phone's OpenGL ES
/// (`test/session/shader_gles_test.dart`).
void shaderCases(ShaderRun? Function(String source) openShader) {
  // The first byte triple of the pixel at column [x], row [y] from the top.
  List<int> at(List<int> rgba, int x, int y) {
    final i = (y * kShaderPixels + x) * 4;
    return rgba.sublist(i, i + 4);
  }

  test('st runs from the bottom left to the top right, always opaque', () {
    final run = openShader(
      'void main() { $_st gl_FragColor = vec4(st, 0, 0); }',
    )!;
    expect(run.animated, isFalse);
    final rgba = run.frame(0);
    expect(rgba, hasLength(kShaderPixels * kShaderPixels * 4));
    const last = kShaderPixels - 1;
    expect(at(rgba, 0, last), [0, 0, 0, 255]);
    expect(at(rgba, last, last), [255, 0, 0, 255]);
    expect(at(rgba, 0, 0), [0, 255, 0, 255]);
    run.dispose();
    expect(() => run.frame(0), throwsA(isA<ShaderError>()));
  });

  test('u_time moves it, whether or not the source declares it', () {
    for (final own in ['', 'uniform float u_time;\n']) {
      final run = openShader(
        '${own}void main() { gl_FragColor = vec4(u_time); }',
      )!;
      expect(run.animated, isTrue);
      expect(run.frame(0).first, 0);
      expect(run.frame(1).first, 255);
      run.dispose();
    }
  });

  test('u_mouse follows the pointer, and starts in the middle', () {
    for (final own in ['', 'uniform vec2 u_mouse;\n']) {
      final run = openShader(
        '${own}void main() {'
        ' gl_FragColor = vec4(u_mouse / u_resolution, 0, 1); }',
      )!;
      expect([run.draggable, run.animated], [true, false]);
      expect(at(run.frame(0), 0, 0), [128, 128, 0, 255]);
      expect(at(run.frame(0, x: 0, y: kShaderPixels * 1.0), 0, 0), [
        0,
        255,
        0,
        255,
      ]);
      run.dispose();
    }
  });

  test('the usual header, #version 100 and fwidth compile', () {
    final run = openShader(
      '#version 100\n#extension GL_OES_standard_derivatives : enable\n'
      '#ifdef GL_ES\nprecision mediump float;\n#endif\n'
      'uniform vec2 u_resolution;\nuniform vec2 u_mouse;\n'
      'void main() { $_st gl_FragColor = vec4(fwidth(st.x)); }',
    )!;
    // Declared, but not used: a drag would change nothing.
    expect(run.draggable, isFalse);
    run.dispose();
  });

  test('noise is the same with the 16 bit floats a phone has', () {
    final run = openShader(
      'precision mediump float;\n'
      'float noise(vec2 p) {\n'
      '  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);\n}\n'
      'void main() {\n'
      '  gl_FragColor = vec4(noise(floor(gl_FragCoord.xy / 8.0)));\n}',
    )!;
    final rgba = run.frame(0);
    var bright = 0;
    for (var i = 0; i < rgba.length; i += 4) {
      if (rgba[i] > 127) bright++;
    }
    expect(bright / (rgba.length / 4), closeTo(0.5, 0.1));
    run.dispose();
  });

  test('a mistake is told with the line of the tutor', () {
    for (final (source, words) in [
      ('void main() {\n  gl_FragColor = vec4(colour);\n}', 'Line 2:'),
      (
        '#extension GL_OES_standard_derivatives : enable\n'
            'void main() {\n  gl_FragColor = vec4(colour);\n}',
        'Line 3:',
      ),
      ('void main() { while (true) {} }', 'Line 1:'),
      ('<script>alert(1)</script>', 'Line 1:'),
      ('varying vec2 v;\nvoid main() { gl_FragColor = v.xxyy; }', 'v'),
    ]) {
      expect(
        () => openShader(source),
        throwsA(
          isA<ShaderError>().having((e) => e.log, 'log', contains(words)),
        ),
        reason: source,
      );
    }
  });

  test('forty shaders one after another: each context is given back', () {
    final first = openShader('void main() { gl_FragColor = vec4(u_time); }')!;
    for (var i = 0; i < 40; i++) {
      openShader('void main() { gl_FragColor = vec4(1); }')!
        ..frame(0)
        ..dispose();
    }
    // A browser keeps 16 contexts and drops the oldest for the next one.
    expect(first.frame(1).first, 255);
    first.dispose();
  });
}
