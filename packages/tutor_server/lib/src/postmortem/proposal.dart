/// The texts of the two tasks that a post-mortem can give to the todo app: what
/// kuhy has to approve, and what failed.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show roundHalfEven;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/store.dart';

/// A share as `3/4 (75%)`.
String shareText(Object? pair) => switch (pair) {
  [final int done, final int all] when all != 0 =>
    '$done/$all (${roundHalfEven(100 * done / all)}%)',
  _ => 'n/a',
};

/// The title of the task to approve.
String approvalTitle(String unit) =>
    'Apply post-mortem $unit: future modules + skills';

String _card(Json card) {
  String said(String name) =>
      card.containsKey(name) ? pythonStrOf(card[name]) : '';
  return '- Q: ${said('front')} A: ${said('back')} (${said('why')})';
}

/// What kuhy has to approve of the revision [entry]; [command] runs the tutor.
String approvalText(Json entry, {required String command}) {
  final unit = entry['unit'];
  final share = shareText((entry['one_shot']! as Json)['post']);
  final earlier = [
    for (final one in objectsIn(entry['earlier']))
      '${pythonStrOf(one['unit'])} ${shareText(one['post'])}',
  ].join(', ');
  final skills = textOr(entry['skills_md']);
  return [
    'Post-theory one-shot rate of `$unit` (revision ${entry['rev']}): $share.',
    '',
    'Earlier units: ${earlier.isEmpty ? 'none' : earlier}',
    '',
    '## Future modules',
    '',
    _howToApprove('$command apply-postmortem $unit'),
    for (final later in objectsIn(entry['future'])) ...[
      '',
      '### ${later['module']}',
      '',
      if (objectsIn(later['cards']) case final cards when cards.isNotEmpty)
        ...cards.map(_card)
      else
        '- (no card proposed)',
    ],
    '',
    '## Skills and generation',
    '',
    if (skills.isEmpty) '(none)' else skills,
  ].join('\n');
}

String _howToApprove(String command) =>
    'Approve, trim or change the cards below, then run `$command`: it '
    'regenerates every listed module with no taught card (the drafter already '
    'reads `lessons.json`), then adds the approved cards.';

/// The title of the task after a failure.
String failureTitle(String unit) => 'Post-mortem $unit failed';

/// What failed, and the one command that tries again.
String failureText(
  String unit,
  int revision,
  String error, {
  required String command,
}) => [
  'The post-mortem of `$unit` (revision $revision) failed: $error',
  '',
  'Nothing changed: no card, report, lesson or revision row was written.',
  'The worker does not retry on its own. To run it again:',
  '',
  '    $command postmortem $unit --retry',
].join('\n');
