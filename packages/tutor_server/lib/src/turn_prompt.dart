/// What the model is sent with each turn: the note of the app, then the words
/// of the learner.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/follow_up_rule.dart';
import 'package:tutor_server/src/picked.dart';
import 'package:tutor_server/src/primer.dart';

/// A check is due after so many active seconds.
const _checkEvery = 600;

/// One message to the model: the note in it, the whole text, and whether the
/// learner tapped his answer to a check.
typedef Prompt = ({String note, String text, bool isTap});

const _ask =
    'Look at each picture. Keep one only if it clearly shows what you meant '
    'to show and helps this learner; drop it if it shows something else, is '
    'unreadable or would mislead. If only part of a picture is what you mean '
    '(one panel of several, a detail of a big scene), crop to that part '
    'instead of steering the learner past the rest: give it as {"picture": '
    '"1", "crop": [left, top, right, bottom]} in percent of its width and '
    'height (0-100, from the top-left), with a small margin so no label or '
    'line is cut; the learner then sees only that part. Reply with the same '
    'structured object: `images` = the pictures to keep, each its number as '
    'a string or a crop as above (e.g. ["1"], [{"picture": "2", "crop": [50, '
    '50, 100, 100]}], or [] to drop all); `message` = your last message '
    'rewritten as the final text the learner reads. Refer only to kept '
    'pictures and describe concretely what is visible in them (no "should '
    'show", no guessing); if you keep none, do not mention pictures. '
    'Pictures with the same request number are alternatives for ONE picture: '
    'keep at most one of them, the best. The learner sees only the kept '
    'pictures, in order: call them the first, the second picture, never by '
    'the numbers above, and say nothing of dropped ones. Keep the teaching '
    'point as it was and put no question in `message`. Copy every other '
    'field from your last turn unchanged, `questions` and `choices` too; the '
    'one change allowed is rewording a question so it points at a kept '
    'picture ("What do you think this device is?").';

/// The texts around the pictures that the model sees before the learner does:
/// what goes before them, and what it has to do. Each of [labels] says what a
/// picture is, in their order.
(String, String) pictureCheck(List<String> labels) {
  final listed = [
    for (final (at, label) in labels.indexed) 'picture ${at + 1}: $label',
  ].join('\n');
  return (
    '[engine note]\n'
        'The learner has NOT seen your last message yet. Your image search '
        'returned these pictures, attached below:\n'
        '$listed\n'
        '[/engine note]',
    _ask,
  );
}

/// The note before the words of the learner. [sinceCheck] are the active
/// seconds since the last check; a turn after the card is done has none due.
String engineNote(
  double active,
  double sinceCheck, {
  required bool isCheckOpen,
  required List<String> notes,
  int attempt = 1,
}) {
  final isDue = sinceCheck >= _checkEvery && !notes.contains(followUpNote);
  return [
    '[engine note]',
    'active_minutes: ${pythonFixed(active / 60, 1)}',
    'minutes_since_last_check: ${pythonFixed(sinceCheck / 60, 1)}',
    ...isCheckOpen ? _openCheck(attempt) : _noCheck(isDue: isDue),
    ...notes,
    '[/engine note]',
  ].join('\n');
}

List<String> _noCheck({required bool isDue}) => [
  if (isDue)
    "check_due: yes - pose one now ON THE TARGET CARD'S ANSWER (if the "
        'learner already gave it correctly, grade that in check_result '
        'instead)'
  else
    'check_due: no',
  'check_open: no',
];

List<String> _openCheck(int attempt) {
  const grade = "grade the learner's answer in check_result";
  final what = attempt >= maxCheckAttempts
      ? ', the last: $grade, pass or not yet. The check closes with this '
            'answer: do NOT pose it again, teach any gap briefly and move on'
      : ': $grade. If not yet, re-teach the gap once and re-pose the SAME '
            'core question in `check`';
  return [
    'check_due: no',
    'check_open: yes - attempt $attempt of $maxCheckAttempts$what',
  ];
}

/// The next message to the model of [talk]: [text], which has the words of the
/// learner [said] or, without them, is an order of the app.
Prompt turnPrompt(
  Conversation talk,
  String text, {
  required Device device,
  String? said,
}) {
  final active = talk.clock.activeSeconds;
  final isTap = isTapped(said ?? '');
  final note = engineNote(
    active,
    active - talk.check.mark,
    isCheckOpen: talk.check.isOpen,
    notes: [
      if (talk.isFollowUp) followUpNote,
      ...talk.notes,
      ...device.notes,
      ...tapNotes(isTap: isTap, isCheckOpen: talk.check.isOpen),
    ],
    attempt: max(1, talk.check.attempt),
  );
  final resumed = talk.resumed.note;
  return (
    note: note,
    text: [
      note,
      if (resumed.isNotEmpty) resumed,
      if ((said ?? '').isEmpty) text else fenceLearner(text),
    ].join('\n'),
    isTap: talk.check.isOpen && isTap,
  );
}
