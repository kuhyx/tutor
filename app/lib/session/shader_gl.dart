/// `openShader`: compiles a tutor's shader, with WebGL on the web build and
/// with the phone's own OpenGL ES on Android; null where there is neither, and
/// the code is shown instead.
library;

export 'shader_gl_io.dart' if (dart.library.js_interop) 'shader_gl_web.dart';
