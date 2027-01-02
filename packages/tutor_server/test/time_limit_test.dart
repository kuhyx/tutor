/// No test has more time than the 30 s that each gets: one that hangs for
/// minutes keeps every other build of this PC waiting.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('no test asks for more time', () {
    final asks = RegExp(r'\bTimeout(\.factor)?\(|\bTimeout\.none\b');
    final found = [
      for (final file in Directory('test').listSync().whereType<File>())
        if (file.path.endsWith('_test.dart') &&
            !file.path.endsWith('/time_limit_test.dart') &&
            asks.hasMatch(file.readAsStringSync()))
          file.path,
    ];
    final config = File('dart_test.yaml');
    if (config.existsSync() &&
        RegExp(
          r'^\s*timeout:',
          multiLine: true,
        ).hasMatch(config.readAsStringSync())) {
      found.add(config.path);
    }
    expect(found, isEmpty, reason: 'split it, or let Python run beside it');
  });
}
