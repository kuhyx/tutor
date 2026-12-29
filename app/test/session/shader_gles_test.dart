/// The phone's shader renderer on real OpenGL ES: this PC's (Mesa, computed by
/// the processor, no screen needed) in place of the phone's.
library;

import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_gl_io.dart';
import 'package:tutor/session/shader_gles.dart';
import 'package:tutor/session/shader_gles_api.dart';
import 'package:tutor/session/shader_run.dart';

import '../support/shader_cases.dart';
import '../support/soft_gl.dart';

const _egl = 'libEGL.so.1';
const _gles = 'libGLESv2.so.2';

ShaderRun? _open(String source) => openGles(source, egl: _egl, gles: _gles);

/// EGL on a device that has the library but nothing to draw on.
class _NoDisplay implements Egl {
  @override
  Ptr Function(Ptr) get getDisplay =>
      (_) => nullptr;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  softGl();
  shaderCases(_open);

  test('a context that was current is current again', () {
    final egl = Egl(DynamicLibrary.open(_egl));
    expect(egl.currentContext(), nullptr);
    _open('void main() { gl_FragColor = vec4(1); }')!
      ..frame(0)
      ..dispose()
      ..dispose(); // twice does no harm
    expect(egl.currentContext(), nullptr);
  });

  test('without the libraries there is no picture, and no error', () {
    const ok = 'void main() {}';
    expect(openGles(ok, egl: 'libnone.so', gles: _gles), isNull);
    expect(openGles(ok, egl: _egl, gles: 'libnone.so'), isNull);
    // Only Android has libraries of these names for sure.
    expect(openShader(ok), isNull);
  });

  test('without a context there is no picture, and no error', () {
    final gl = Gles(DynamicLibrary.open(_gles));
    expect(openOn('void main() {}', _NoDisplay(), gl), isNull);
  });

  test('on Android the system libraries are asked for', () {
    // A loop is refused before any library is opened.
    expect(
      () => openShader('void main() { for (;;) {} }', android: true),
      throwsA(isA<ShaderError>()),
    );
  });
}
