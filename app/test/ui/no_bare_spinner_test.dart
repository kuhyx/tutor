import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// kuhy, 2026-12-24: every loading screen shows the step it is on, how many
// remain and the time waited. A bare spinner shows none of that.
void main() {
  test('no screen draws a loader of its own', () {
    // The others draw a share, not a wait: a due ring, cards taught, recall,
    // cards read, the question of a round.
    const allowed = {
      'step_bar.dart',
      'relay_cue.dart',
      'home_body.dart',
      'learn_rows.dart',
      'card_state.dart',
      'read_parts.dart',
      'composer_phone.dart',
    };
    final bare = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !allowed.contains(file.uri.pathSegments.last) &&
            file.readAsStringSync().contains('ProgressIndicator('))
          file.path,
    ];
    expect(bare, isEmpty, reason: 'show a StepBar (ui/step_bar.dart)');
  });
}
