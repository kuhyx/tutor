/// The cards of a finished unit: how each was taught and reviewed.
///
/// What says that a card was hard is how often its reviews were "again".
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show Grade;
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _mostPath = 600;

/// One live card of the unit.
class UnitCard {
  new _({
    required this.id,
    required this.module,
    required this.front,
    required this.back,
    required this.path,
    required CardFold? fold,
  }) : isTaught = fold?.taught ?? false,
       reviews = fold?.reviews.length ?? 0,
       again = (fold?.reviews ?? const []).where((answer) {
         final (_, rating) = answer;
         return rating == Grade.again.value;
       }).length;

  /// Its id.
  final String id;

  /// Its module.
  final String module;

  /// The question.
  final String front;

  /// The answer.
  final String back;

  /// The plan of the questions about it, as JSON; empty if it is old.
  final String path;

  /// Whether he knows it.
  final bool isTaught;

  /// Its answers since it was taught.
  final int reviews;

  /// Those that said "again".
  final int again;

  /// It, as a block of the prompt.
  String get block {
    final state = isTaught ? 'taught' : 'not taught';
    return '[$id] ($module, $state, $reviews reviews, $again Again)\n'
        'Q: $front\nA: $back${path.isEmpty ? '' : '\nPath: $path'}';
  }
}

String _shortPath(Object? path) {
  if (!pythonTruthOf(path)) return '';
  final text = pythonJsonEncode(path, ascii: false);
  return lengthOf(text) <= _mostPath
      ? text
      : '${firstChars(text, _mostPath)} [...]';
}

/// The live cards of [modules], in the order of the modules.
List<UnitCard> unitCards(Curriculum all, String subject, List<String> modules) {
  final folded = all.fold().cards;
  final paths = all.paths.load(subject);
  final live =
      [
        for (final MapEntry(key: id, value: card)
            in all.subjects.cards(subject).entries)
          if (modules.contains(card.module) && !card.isSuspended)
            (modules.lastIndexOf(card.module), id, card),
      ]..sort((a, b) {
        final byModule = a.$1 - b.$1;
        if (byModule != 0) return byModule;
        final byOrder = a.$3.order.compareTo(b.$3.order);
        return byOrder == 0 ? compareByCodePoint(a.$2, b.$2) : byOrder;
      });
  return [
    for (final (_, id, card) in live)
      UnitCard._(
        id: id,
        module: card.module,
        front: card.front,
        back: card.back,
        path: switch (paths[id]) {
          final Json found when found['rev'] == card.rev => _shortPath(
            found['path'],
          ),
          _ => '',
        },
        fold: folded[(subject, id)],
      ),
  ];
}

/// The titles and the summaries of [modules], one in a line.
String moduleLines(Curriculum all, String subject, List<String> modules) {
  final plan = all.subjects.plan(subject);
  return [
    for (final id in modules)
      if (plan?.module(id) case final one?)
        '- ${one.id}: ${one.title}. ${one.summary}',
  ].join('\n');
}

/// A module that comes after the unit, with the number of its live cards.
typedef LaterModule = ({String id, String title, String summary, int cards});

/// The modules after the last of [modules] in the plan.
List<LaterModule> laterModules(
  Curriculum all,
  String subject,
  List<String> modules,
) {
  final plan = all.subjects.plan(subject);
  if (plan == null) return [];
  final last = plan.modules.lastIndexWhere((one) => modules.contains(one.id));
  final cards = all.subjects.cards(subject).values;
  return [
    if (last >= 0)
      for (final one in plan.modules.skip(last + 1))
        (
          id: one.id,
          title: one.title,
          summary: one.summary,
          cards: liveCards(cards, one.id),
        ),
  ];
}
