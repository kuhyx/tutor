/// The system prompt of a session: the rules, the card, and what is known
/// around it.
library;

import 'package:tutor_server/src/card_check.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/card_visual.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/deck_rule.dart';
import 'package:tutor_server/src/path_prompt.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/struggle.dart';
import 'package:tutor_server/src/struggle_rule.dart';
import 'package:tutor_server/src/system_prompt.dart';
import 'package:tutor_server/src/theory_phase.dart';

// The cards that opened with a number he worked out himself were the ones he
// never forgot.
const _toy =
    '# Opening (LeetCode subject)\n'
    'Open the target card with a toy of at most four concrete numbers (e.g. '
    'nums = [2, 5, 1]) and ask kuhy to compute the value himself before any '
    "term or formula is named; build the card's answer from his number.\n"
    '\n';

String _others(List<DeckCard> cards, Topic topic) {
  final byTopic = <String, (Topic, List<String>)>{};
  for (final card in cards) {
    if (card.topic.stem == topic.stem) continue;
    byTopic
        .putIfAbsent(card.topic.stem, () => (card.topic, []))
        .$2
        .add(card.id);
  }
  if (byTopic.isEmpty) return '';
  final listed = [
    for (final (topic, ids) in byTopic.values)
      '- ${topic.stem} (${topic.title}): ${ids.join(', ')}\n',
  ].join();
  return '# Other topics of this subject\n$listed\n';
}

String _line(DeckCard card, DeckCard target) =>
    '- ${card.id}: ${card.front}'
    '${card.id == target.id ? ' (the target card)' : ''}\n';

String _attempts(Rework found) =>
    "# kuhy's own attempts on this problem (context only, never a grade)\n"
    '${found.text}\n\n';

String _mastered(List<String> known) =>
    '# Already mastered concepts\n'
    '${known.isEmpty ? '(none yet)' : known.join(', ')}\n';

String _deck(List<DeckCard> cards, DeckCard target) {
  final listed = [
    for (final card in cards)
      if (card.topic.stem == target.topic.stem) _line(card, target),
  ].join();
  return listed.isEmpty ? '' : '# Cards of this topic\n$listed\n';
}

String _target(DeckCard card) => [
  '# Target card\n',
  'topic: ${card.topic.title}\nid: ${card.id}\n',
  'question: ${card.front}\nanswer (do not reveal early): ${card.back}\n',
  'source: ${card.source}\nverbatim excerpt: ${card.excerpt}\n',
  if (card.mnemonic.isNotEmpty) 'mnemonic: ${card.mnemonic}\n',
  if (card.code.isNotEmpty) 'skeleton:\n${card.code}\n',
  visualSection(card.visual),
  '\n',
].join();

/// The prompt for a session on [card] of [source]; [struggle] when he keeps
/// failing it. [rework] knows what he did on a problem.
String lessonPrompt(
  CardSource source,
  DeckCard card, {
  required ReworkHistory rework,
  required void Function(String) warn,
  Struggle? struggle,
}) {
  final cards = source.cards();
  final path = source.path(card.id);
  final slug = slugOf(card.source);
  final hasPath = path != null && path.isNotEmpty;
  // The log shows that a session ran with its path.
  warn(
    'tutor prompt for ${source.subject}/${card.id}: interrogation path '
    '${hasPath ? 'given' : 'absent'}',
  );
  final rule = '${struggle == null ? '' : struggleRule}$deckRule';
  return [
    '${systemPrompt(source.profile, struggle: rule)}\n',
    _target(card),
    pathSection(path),
    if (gatedSubjects.contains(source.subject)) _toy,
    checkSection(source, card.id),
    if (struggle != null) struggleSection(struggle),
    if (slug != null) _attempts(rework.of(slug)),
    _deck(cards, card),
    _others(cards, card.topic),
    _mastered(source.mastered()),
  ].join();
}
