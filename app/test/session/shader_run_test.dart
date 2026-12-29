import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_run.dart';

void main() {
  const main = 'void main() {}';

  test('one line goes first: the precision and the missing uniforms', () {
    expect(runnable(main), (
      code:
          'precision highp float; uniform vec2 u_resolution; '
          'uniform float u_time; uniform vec2 u_mouse;\n$main',
      added: 1,
    ));
    const own =
        'uniform vec2 u_resolution;\nuniform highp float u_time;\n'
        'uniform vec2 u_mouse;\n';
    expect(runnable('$own$main').code, 'precision highp float;\n$own$main');
  });

  test('a uniform only named in a comment is still declared', () {
    const note = '// uniform float u_time;\n/* uniform vec2 u_resolution; */';
    expect(
      runnable('$note\n$main').code,
      contains('uniform float u_time; uniform vec2 u_mouse;\n//'),
    );
    expect(
      runnable(note).code,
      startsWith('precision highp float; uniform vec2'),
    );
  });

  test('#version 100 goes, as it may not follow the added line', () {
    expect(runnable('#version 100\n$main').code, endsWith('u_mouse;\n\n$main'));
    expect(runnable('#version 300 es\n$main').code, contains('300 es'));
  });

  test('every float is highp: a phone computes mediump with 16 bits', () {
    final code = runnable(
      'precision mediump float;\nlowp float a;\nfloat mediumpish;\n$main',
    ).code;
    expect(
      code,
      endsWith(
        '\nprecision highp float;\nhighp float a;\nfloat mediumpish;\n$main',
      ),
    );
  });

  test('#extension lines go to the top, the others keep their place', () {
    const on = '#extension GL_OES_standard_derivatives : enable';
    final (:code, :added) = runnable('#version 100\n$on\n// $on\n$main');
    expect(code, startsWith('$on\nprecision highp float;'));
    expect(code, endsWith('u_mouse;\n\n\n// $on\n$main'));
    expect(added, 2);
    // The mistake on line 4 of the tutor is on line 6 of the code.
    expect(readableLog('ERROR: 0:6: x', added: added), 'Line 4: x');
  });

  test('a loop that may never end is told with its line', () {
    const words = ': This type of loop is not allowed';
    expect(
      openLoop('void main() {\n while (true) {}}'),
      "Line 2: 'while' $words",
    );
    expect(openLoop('/* a\n b */ do {} while (x);'), "Line 2: 'do' $words");
    expect(openLoop('for (;;) {}'), "Line 1: 'for' $words");
    expect(openLoop('for (int i = 0; ; i++) {}'), "Line 1: 'for' $words");
    expect(
      openLoop('// while\nfor (int i = 0; i < 8; i++) { float dot1 = f(a); }'),
      isNull,
    );
  });

  test('a log counts the lines of the tutor, not the added one', () {
    for (final (driver, log) in [
      (
        'ANGLE',
        "ERROR: 0:4: 'colour' : undeclared identifier\n"
            "WARNING: 0:12: 'x' : odd\n\u0000",
      ),
      (
        'Mali',
        "0:4: L0002: 'colour' : undeclared identifier\n"
            "0:12: P0001: 'x' : odd",
      ),
      (
        'Mesa',
        "0:4(17): 'colour' : undeclared identifier\n0:12(1): 'x' : odd\n",
      ),
    ]) {
      expect(
        readableLog(log),
        "Line 3: 'colour' : undeclared identifier\nLine 11: 'x' : odd",
        reason: driver,
      );
    }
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
