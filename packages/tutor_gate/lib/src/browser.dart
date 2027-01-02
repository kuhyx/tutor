/// Opens the tutor in the browser of the user, for a PC without the hold.
library;

import 'dart:io';

import 'package:gatelock_window/gatelock_window.dart' show warnOnStderr;

/// The tutor on this PC.
const kTutorPage = 'http://127.0.0.1:8778/app/';

/// What may open a page, the best first.
const kOpeners = ['xdg-open', 'x-www-browser', 'firefox'];

/// The browser of the user.
class Browser {
  /// Looks for it in the PATH of [environment].
  new(this.environment);

  /// What this program was started with.
  final Map<String, String> environment;

  /// The program that opens a page; null without one.
  String? get opener {
    final folders = (environment['PATH'] ?? '').split(':');
    for (final name in kOpeners) {
      for (final folder in folders) {
        final file = File('$folder/$name');
        final stat = file.statSync();
        final isProgram =
            stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0;
        if (folder.isNotEmpty && isProgram) return file.path;
      }
    }
    return null;
  }

  /// Opens the tutor; false when that failed. The browser lives on when the
  /// lock ends.
  Future<bool> open() async {
    final program = opener;
    if (program == null) return false;
    try {
      await Process.start(
        program,
        [kTutorPage],
        environment: environment,
        includeParentEnvironment: false,
        mode: ProcessStartMode.detached,
      );
      return true;
    } on ProcessException catch (error) {
      warnOnStderr('could not open the tutor: $error');
      return false;
    }
  }
}
