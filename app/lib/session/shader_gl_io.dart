/// The phone half of `shader_gl.dart`.
library;

import 'dart:io' show Platform;

import 'package:tutor/session/shader_gles.dart';
import 'package:tutor/session/shader_run.dart';

/// Compiles [source] with the phone's OpenGL ES. Null off Android (the desktop
/// app is the web build). Throws a [ShaderError] when it does not compile.
ShaderRun? openShader(String source, {bool? android}) =>
    android ?? Platform.isAndroid
    ? openGles(source, egl: 'libEGL.so', gles: 'libGLESv2.so')
    : null;
