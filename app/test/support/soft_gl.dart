import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Has Mesa draw with the processor and without a screen. Call it before the
/// first test: Mesa reads these when a test opens the library.
void softGl() {
  final setenv = DynamicLibrary.process()
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)
      >('setenv');
  void env(String name, String value) => using(
    (a) => setenv(
      name.toNativeUtf8(allocator: a),
      value.toNativeUtf8(allocator: a),
      1,
    ),
  );
  env('EGL_PLATFORM', 'surfaceless');
  env('LIBGL_ALWAYS_SOFTWARE', '1');
}
