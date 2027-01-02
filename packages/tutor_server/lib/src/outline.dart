/// A module is written in two steps: an outline, then each card in a call of
/// its own, side by side. So it takes about as long as its slowest card.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/draft_prompt.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/store.dart';

/// The form of an outline.
final Json outlineForm = objectForm({
  'cards': listForm(objectForm({'id': textForm, 'front': textForm})),
});

/// What the first step adds to the question.
const outlineStep =
    '\n'
    '\n'
    'STEP 1 OF 2 (outline). Do not write the cards yet. List the cards you '
    'would write for this module, in the order of your answer (simplest '
    'first, item cards before the list card that requires them), each by its '
    '`id` and its `front` (the exact question), within the card limit. In '
    'step 2 every card is written on its own from this list, so each front '
    'must ask a different question.';

/// A card of an outline.
typedef Outlined = ({String id, String front});

/// The outline of a module, and who writes one card of it.
typedef CardPlan = ({
  List<Outlined> outline,
  Future<List<Object?>> Function(Outlined one) write,
});

String _cardStep(List<Outlined> outline, Outlined one) {
  final listed = [for (final (:id, :front) in outline) '- $id: $front']
      .join('\n');
  return "\n\nSTEP 2 OF 2 (one card). The module's cards were outlined as "
      'follows (id: front), in order:\n$listed\n'
      'Write ONLY card `${one.id}` (front: ${one.front}), with every field, '
      'following every rule above. Keep its id and its question (you may '
      'tighten the wording). The other cards are written by others at the '
      'same time: do not ask what they ask; `requires` may name their ids. '
      'Answer with exactly one card.';
}

List<Outlined> _read(Json found, int most) {
  final cards = <String, String>{};
  if (found['cards'] case final List<Object?> all) {
    for (final one in all) {
      if (one case {'id': final String id, 'front': final String front}
          when pythonStrip(id).isNotEmpty) {
        cards.putIfAbsent(id, () => front);
      }
    }
  }
  return [
    for (final MapEntry(key: id, value: front) in cards.entries.take(most))
      (id: id, front: front),
  ];
}

/// [planner] makes an outline of at most [most] cards for the question [text];
/// [model] then writes each card.
Future<CardPlan> planCards(
  AskModel model,
  String rules,
  String text,
  int most, {
  required AskModel planner,
}) async {
  final outline = _read(
    await planner(rules, '$text$outlineStep', outlineForm),
    most,
  );
  return (
    outline: outline,
    write: (Outlined one) async {
      final found = await model(
        rules,
        '$text${_cardStep(outline, one)}',
        cardsForm,
      );
      return switch (found['cards']) {
        final List<Object?> cards => [...cards.take(1)],
        _ => const <Object?>[],
      };
    },
  );
}
