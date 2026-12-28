/// `openShader`: compiles a tutor's shader with WebGL on the web build; null
/// everywhere else, where there is no WebGL and the code is shown instead.
library;

export 'shader_gl_io.dart' if (dart.library.js_interop) 'shader_gl_web.dart';
