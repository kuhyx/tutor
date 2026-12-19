/// Ctrl+V of files on the web build, in a real browser (the VM suite skips
/// it): `CHROME_EXECUTABLE=/usr/lib/chromium/chromium fvm flutter test
/// --platform chrome test/web_only/paste_probe_test.dart`. Flutter's web
/// text input only calls preventDefault on a paste (when selection is off),
/// never stopPropagation, so a paste typed into the report box still
/// reaches the document listener in `paste_files_web.dart`.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/feedback/paste_files.dart';
import 'package:web/web.dart' as web;

void main() {
  test('a file pasted into a focused text input reaches pastedFiles', () async {
    final area =
        web.document.createElement('textarea') as web.HTMLTextAreaElement;
    web.document.body!.append(area);
    // The paste lands on a focused input, as on Flutter's hidden one.
    area.focus();
    final got = <String>[];
    final sub = pastedFiles().listen(
      (f) => got.add('${f.name}:${f.bytes.length}'),
    );
    final dt = web.DataTransfer();
    dt.items
      ..add(web.File(['%PDF-1.4 x'.toJS].toJS, 'rules.pdf'))
      ..add(web.File([''.toJS].toJS, ''));
    area.dispatchEvent(
      web.ClipboardEvent(
        'paste',
        web.ClipboardEventInit(bubbles: true, clipboardData: dt),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(got, ['rules.pdf:10', 'pasted.png:0']);
    await sub.cancel();
    // After the dialog closes, pastes are no longer caught.
    area.dispatchEvent(
      web.ClipboardEvent(
        'paste',
        web.ClipboardEventInit(bubbles: true, clipboardData: dt),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(got, hasLength(2));
  });
}
