/// The tutor's shaders on real WebGL (the VM suite skips it):
/// `CHROME_EXECUTABLE=/usr/lib/chromium/chromium fvm flutter test --platform
/// chrome test/web_only/shader_gl_test.dart`.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/session/shader_gl.dart';

import '../support/shader_cases.dart';

void main() => shaderCases(openShader);
