/// What the start page (`web/index.html`) did before the app was there: the
/// app's first wait goes on from it, with one count and one clock.
library;

export 'page_load_io.dart' if (dart.library.js_interop) 'page_load_web.dart';
