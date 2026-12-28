/// The non-web half of `shader_gl.dart`.
library;

import 'package:tutor/session/shader_run.dart';

/// No WebGL off the web.
ShaderRun? openShader(String source) => null;
