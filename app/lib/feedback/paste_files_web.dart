/// The web half of `paste_files.dart`: Ctrl+V of images and files (the
/// page's `paste` event, `clipboardData.files`).
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:tutor/feedback/feedback_sender.dart';
import 'package:web/web.dart' as web;

/// Files pasted into the page while someone listens.
// coverage:ignore-start
Stream<Attachment> pastedFiles() {
  late final StreamController<Attachment> out;
  void onPaste(web.Event event) {
    final files = (event as web.ClipboardEvent).clipboardData?.files;
    if (files == null) return;
    for (var i = 0; i < files.length; i++) {
      final file = files.item(i);
      if (file == null) continue;
      unawaited(
        file.arrayBuffer().toDart.then((buf) {
          if (!out.isClosed) {
            final name = file.name.isEmpty ? 'pasted.png' : file.name;
            out.add((name: name, bytes: buf.toDart.asUint8List()));
          }
        }),
      );
    }
  }

  final listener = onPaste.toJS;
  out = StreamController<Attachment>(
    onListen: () => web.document.addEventListener('paste', listener),
    onCancel: () => web.document.removeEventListener('paste', listener),
  );
  return out.stream;
}
// coverage:ignore-end
