/// The few EGL and OpenGL ES 2 calls `shader_gles.dart` makes, bound straight
/// from the system's libraries: no Kotlin channel, which an app that embeds
/// this package would not have.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// An EGL handle, or memory a call takes as it is.
typedef Ptr = Pointer<Void>;

/// An array of EGL attributes or one GL result.
typedef Ints = Pointer<Int32>;

/// EGL: the context and its off-screen surface.
class Egl {
  /// Looks the calls up in [lib].
  new(DynamicLibrary lib)
    : getDisplay = lib.lookupFunction<Ptr Function(Ptr), Ptr Function(Ptr)>(
        'eglGetDisplay',
      ),
      initialize = lib
          .lookupFunction<
            Uint32 Function(Ptr, Ints, Ints),
            int Function(Ptr, Ints, Ints)
          >('eglInitialize'),
      chooseConfig = lib
          .lookupFunction<
            Uint32 Function(Ptr, Ints, Pointer<Ptr>, Int32, Ints),
            int Function(Ptr, Ints, Pointer<Ptr>, int, Ints)
          >('eglChooseConfig'),
      createSurface = lib
          .lookupFunction<
            Ptr Function(Ptr, Ptr, Ints),
            Ptr Function(Ptr, Ptr, Ints)
          >('eglCreatePbufferSurface'),
      createContext = lib
          .lookupFunction<
            Ptr Function(Ptr, Ptr, Ptr, Ints),
            Ptr Function(Ptr, Ptr, Ptr, Ints)
          >('eglCreateContext'),
      makeCurrent = lib
          .lookupFunction<
            Uint32 Function(Ptr, Ptr, Ptr, Ptr),
            int Function(Ptr, Ptr, Ptr, Ptr)
          >('eglMakeCurrent'),
      currentDisplay = lib.lookupFunction<Ptr Function(), Ptr Function()>(
        'eglGetCurrentDisplay',
      ),
      currentSurface = lib
          .lookupFunction<Ptr Function(Int32), Ptr Function(int)>(
            'eglGetCurrentSurface',
          ),
      currentContext = lib.lookupFunction<Ptr Function(), Ptr Function()>(
        'eglGetCurrentContext',
      ),
      destroySurface = lib
          .lookupFunction<Uint32 Function(Ptr, Ptr), int Function(Ptr, Ptr)>(
            'eglDestroySurface',
          ),
      destroyContext = lib
          .lookupFunction<Uint32 Function(Ptr, Ptr), int Function(Ptr, Ptr)>(
            'eglDestroyContext',
          );

  // Each is EGL's own call of that name.
  // ignore_for_file: public_member_api_docs
  final Ptr Function(Ptr) getDisplay;
  final int Function(Ptr, Ints, Ints) initialize;
  final int Function(Ptr, Ints, Pointer<Ptr>, int, Ints) chooseConfig;
  final Ptr Function(Ptr, Ptr, Ints) createSurface;
  final Ptr Function(Ptr, Ptr, Ptr, Ints) createContext;
  final int Function(Ptr, Ptr, Ptr, Ptr) makeCurrent;
  final Ptr Function() currentDisplay;
  final Ptr Function(int) currentSurface;
  final Ptr Function() currentContext;
  final int Function(Ptr, Ptr) destroySurface;
  final int Function(Ptr, Ptr) destroyContext;
}

typedef _LogC = Void Function(Uint32, Int32, Ints, Pointer<Utf8>);
typedef _Log = void Function(int, int, Ints, Pointer<Utf8>);
typedef _GetC = Void Function(Uint32, Uint32, Ints);
typedef _Get = void Function(int, int, Ints);
typedef _OneC = Void Function(Uint32);
typedef _One = void Function(int);
typedef _TwoC = Void Function(Uint32, Uint32);
typedef _Two = void Function(int, int);
typedef _NewC = Void Function(Int32, Ints);
typedef _New = void Function(int, Ints);
typedef _NameC = Int32 Function(Uint32, Pointer<Utf8>);
typedef _Name = int Function(int, Pointer<Utf8>);

/// OpenGL ES 2: one program that draws one triangle into one texture.
class Gles {
  /// Looks the calls up in [lib].
  new(DynamicLibrary lib)
    : createShader = lib
          .lookupFunction<Uint32 Function(Uint32), int Function(int)>(
            'glCreateShader',
          ),
      shaderSource = lib
          .lookupFunction<
            Void Function(Uint32, Int32, Pointer<Pointer<Utf8>>, Ints),
            void Function(int, int, Pointer<Pointer<Utf8>>, Ints)
          >('glShaderSource'),
      compileShader = lib.lookupFunction<_OneC, _One>('glCompileShader'),
      getShader = lib.lookupFunction<_GetC, _Get>('glGetShaderiv'),
      shaderLog = lib.lookupFunction<_LogC, _Log>('glGetShaderInfoLog'),
      createProgram = lib.lookupFunction<Uint32 Function(), int Function()>(
        'glCreateProgram',
      ),
      attachShader = lib.lookupFunction<_TwoC, _Two>('glAttachShader'),
      linkProgram = lib.lookupFunction<_OneC, _One>('glLinkProgram'),
      getProgram = lib.lookupFunction<_GetC, _Get>('glGetProgramiv'),
      programLog = lib.lookupFunction<_LogC, _Log>('glGetProgramInfoLog'),
      newTextures = lib.lookupFunction<_NewC, _New>('glGenTextures'),
      bindTexture = lib.lookupFunction<_TwoC, _Two>('glBindTexture'),
      sizeTexture = lib
          .lookupFunction<
            Void Function(
              Uint32,
              Int32,
              Int32,
              Int32,
              Int32,
              Int32,
              Uint32,
              Uint32,
              Ptr,
            ),
            void Function(int, int, int, int, int, int, int, int, Ptr)
          >('glTexImage2D'),
      newFramebuffers = lib.lookupFunction<_NewC, _New>('glGenFramebuffers'),
      bindFramebuffer = lib.lookupFunction<_TwoC, _Two>('glBindFramebuffer'),
      drawInto = lib
          .lookupFunction<
            Void Function(Uint32, Uint32, Uint32, Uint32, Int32),
            void Function(int, int, int, int, int)
          >('glFramebufferTexture2D'),
      viewport = lib
          .lookupFunction<
            Void Function(Int32, Int32, Int32, Int32),
            void Function(int, int, int, int)
          >('glViewport'),
      useProgram = lib.lookupFunction<_OneC, _One>('glUseProgram'),
      attribute = lib.lookupFunction<_NameC, _Name>('glGetAttribLocation'),
      uniform = lib.lookupFunction<_NameC, _Name>('glGetUniformLocation'),
      uniform1f = lib
          .lookupFunction<
            Void Function(Int32, Float),
            void Function(int, double)
          >('glUniform1f'),
      uniform2f = lib
          .lookupFunction<
            Void Function(Int32, Float, Float),
            void Function(int, double, double)
          >('glUniform2f'),
      enableAttribute = lib.lookupFunction<_OneC, _One>(
        'glEnableVertexAttribArray',
      ),
      attributePointer = lib
          .lookupFunction<
            Void Function(Uint32, Int32, Uint32, Uint8, Int32, Pointer<Float>),
            void Function(int, int, int, int, int, Pointer<Float>)
          >('glVertexAttribPointer'),
      drawArrays = lib
          .lookupFunction<
            Void Function(Uint32, Int32, Int32),
            void Function(int, int, int)
          >('glDrawArrays'),
      readPixels = lib
          .lookupFunction<
            Void Function(
              Int32,
              Int32,
              Int32,
              Int32,
              Uint32,
              Uint32,
              Pointer<Uint8>,
            ),
            void Function(int, int, int, int, int, int, Pointer<Uint8>)
          >('glReadPixels'),
      getError = lib.lookupFunction<Uint32 Function(), int Function()>(
        'glGetError',
      );

  final int Function(int) createShader;
  final void Function(int, int, Pointer<Pointer<Utf8>>, Ints) shaderSource;
  final void Function(int) compileShader;
  final void Function(int, int, Ints) getShader;
  final void Function(int, int, Ints, Pointer<Utf8>) shaderLog;
  final int Function() createProgram;
  final void Function(int, int) attachShader;
  final void Function(int) linkProgram;
  final void Function(int, int, Ints) getProgram;
  final void Function(int, int, Ints, Pointer<Utf8>) programLog;
  final void Function(int, Ints) newTextures;
  final void Function(int, int) bindTexture;
  final void Function(int, int, int, int, int, int, int, int, Ptr) sizeTexture;
  final void Function(int, Ints) newFramebuffers;
  final void Function(int, int) bindFramebuffer;
  final void Function(int, int, int, int, int) drawInto;
  final void Function(int, int, int, int) viewport;
  final void Function(int) useProgram;
  final int Function(int, Pointer<Utf8>) attribute;
  final int Function(int, Pointer<Utf8>) uniform;
  final void Function(int, double) uniform1f;
  final void Function(int, double, double) uniform2f;
  final void Function(int) enableAttribute;
  final void Function(int, int, int, int, int, Pointer<Float>) attributePointer;
  final void Function(int, int, int) drawArrays;
  final void Function(int, int, int, int, int, int, Pointer<Uint8>) readPixels;
  final int Function() getError;
}
