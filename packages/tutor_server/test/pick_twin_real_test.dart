/// The pick, its refusals, the due gate and advance: the same as in Python, on
/// a copy of the real subjects.
///
/// A file of its own: the files of a suite run side by side.
@TestOn('linux')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'pick_steps.dart';
import 'subjects.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_pick'));
  tearDown(() => folder.deleteSync(recursive: true));

  final real = Directory('${Platform.environment['HOME']}/.local/share/tutor');
  test(
    'the real subjects',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await comparePicks(
        folder,
        [(to) => copySubjects(real, to)],
        [now - 400 * hour, now, now + 400 * hour],
      );
    },
    skip: real.existsSync() ? false : 'no data on this machine',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
