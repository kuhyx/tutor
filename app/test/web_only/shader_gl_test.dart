/// The tutor's shaders on real WebGL (the VM suite skips it):
/// `CHROME_EXECUTABLE=/usr/lib/chromium/chromium fvm flutter test --platform
/// chrome test/web_only/shader_gl_test.dart`.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_gl.dart';
import 'package:tutor/session/shader_run.dart';

const _st = 'vec2 st = gl_FragCoord.xy / u_resolution;';

void main() {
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

  test('the usual header, #version 100 and fwidth compile', () {
    openShader(
      '#version 100\n#extension GL_OES_standard_derivatives : enable\n'
      '#ifdef GL_ES\nprecision mediump float;\n#endif\n'
      'uniform vec2 u_resolution;\nuniform vec2 u_mouse;\n'
      'void main() { $_st gl_FragColor = vec4(fwidth(st.x)); }',
    )!.dispose();
  });

  test('a mistake is told with the line of the tutor', () {
    for (final (source, words) in [
      ('void main() {\n  gl_FragColor = vec4(colour);\n}', 'Line 2:'),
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
