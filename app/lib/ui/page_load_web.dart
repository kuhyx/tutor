/// The web half of `page_load.dart`.
library;

import 'dart:js_interop';

@JS('tutorLoad')
external _PageLoad? get _pageLoad;

@JS('performance')
external _Performance get _performance;

extension type _PageLoad._(JSObject _) implements JSObject {
  external int get steps;
}

extension type _Performance._(JSObject _) implements JSObject {
  external double now();
}

/// How many steps the page showed, all over by now, and when it was opened.
({int steps, DateTime? since}) pageLoad() => (
  steps: _pageLoad?.steps ?? 0,
  since: DateTime.now().subtract(
    Duration(milliseconds: _performance.now().round()),
  ),
);
