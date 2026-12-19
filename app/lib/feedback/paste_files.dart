/// Ctrl+V of files into the report dialog: the page's `paste` event on the
/// web build, nothing on the phone (its keyboard pastes only text).
library;

export 'paste_files_io.dart'
    if (dart.library.js_interop) 'paste_files_web.dart';
