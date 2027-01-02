/// The rules of the tutor for one subject: the head of each system prompt.
library;

import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/prompt_head.dart';
import 'package:tutor_server/src/prompt_tail.dart';
import 'package:tutor_server/src/python_text.dart';

/// How long a turn may look things up, in seconds.
const researchSeconds = 90;

const _styleHead =
    '# Card style the learner asked for\n'
    'Every card you add or rewrite in `card_edits` (rule 15) follows it';
final _slot = RegExp(r'\$(?:\{(\w+)\}|(\w+)|(\$))');

/// The rules with the words of [profile]; [struggle] is rule 16, in a session
/// on a card that keeps failing.
String systemPrompt(Profile profile, {String struggle = ''}) {
  final words = {
    ...profile.slots,
    'research_seconds': '$researchSeconds',
    'struggle': struggle,
  };
  final rules = '$promptHead$promptTail'.replaceAllMapped(
    _slot,
    (found) => found[3] ?? words[found[1] ?? found[2]]!,
  );
  return [
    rules,
    if (profile.style.isNotEmpty) '\n$_styleHead:\n${profile.style}\n',
    for (final (title, style) in profile.topicStyles)
      '\n$_styleHead on the topic ${reprOf(title)} only:\n$style\n',
  ].join();
}
