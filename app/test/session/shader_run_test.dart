import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_run.dart';

void main() {
  const main = 'void main() {}';

  test('one line goes first: the precision and the missing uniforms', () {
    expect(
      runnable(main),
      'precision mediump float; uniform vec2 u_resolution; '
      'uniform float u_time;\n$main',
    );
    const own = 'uniform vec2 u_resolution;\nuniform highp float u_time;\n';
    expect(runnable('$own$main'), 'precision mediump float;\n$own$main');
  });

  test('a uniform only named in a comment is still declared', () {
    const note = '// uniform float u_time;\n/* uniform vec2 u_resolution; */';
    expect(runnable('$note\n$main'), contains('uniform float u_time;\n//'));
    expect(runnable(note), startsWith('precision mediump float; uniform vec2'));
  });

  test('#version 100 goes, as it may not follow the added line', () {
    expect(runnable('#version 100\n$main'), endsWith('u_time;\n\n$main'));
    expect(runnable('#version 300 es\n$main'), contains('#version 300 es'));
  });

  test('a log counts the lines of the tutor, not the added one', () {
    expect(
      readableLog(
        "ERROR: 0:4: 'colour' : undeclared identifier\n"
        "WARNING: 0:12: 'x' : odd\n\u0000",
      ),
      "Line 3: 'colour' : undeclared identifier\nLine 11: 'x' : odd",
    );
    expect(readableLog(null), 'The shader does not compile.');
    expect(readableLog('\u0000'), 'The shader does not compile.');
    final e = ShaderError(readableLog('ERROR: 0:2: x'));
    expect('$e', 'ShaderError: Line 1: x');
  });

  test('the top row comes first', () {
    final up = Uint8List.fromList([1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3]);
    expect(topRowFirst(up, 1), [3, 3, 3, 3, 2, 2, 2, 2, 1, 1, 1, 1]);
  });
}
