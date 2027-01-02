/// The plan around one module, for each model call that must stay inside it.
///
/// The model that writes cards sees the title and the summary of every other
/// module. Earlier ones are taught already, so a card on them comes twice;
/// later ones teach their own topic, so it is left to them.
library;

import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/records.dart';

/// What the models are told about where a card belongs.
const scopeRule =
    'Every card belongs to the ONE module of the plan whose description fits '
    'it best. A module may name a part or system that another module covers '
    'only at the level of what it is and what it does for the whole; how it '
    'works inside (its parts, mechanisms, steps, types, numbers) belongs to '
    'the module that covers it. Content of an earlier module is a duplicate '
    'here.';

/// The other modules of [plan] in the order of teaching. All are earlier ones
/// when [module] is not in it.
(List<Module> earlier, List<Module> later) neighboursOf(
  Plan? plan,
  Module module,
) {
  final all = plan?.modules ?? const <Module>[];
  final at = all.indexWhere((one) => one.id == module.id);
  return at < 0 ? (all, const []) : (all.sublist(0, at), all.sublist(at + 1));
}

String _listed(List<Module> modules) => modules.isEmpty
    ? '(none)'
    : [for (final one in modules) '- ${one.id} "${one.title}": ${one.summary}']
          .join('\n');

/// The other modules as a part of a prompt.
String planAround(Plan? plan, Module module) {
  final (earlier, later) = neighboursOf(plan, module);
  return 'Earlier modules (already taught; a card on their content is a '
      'duplicate):\n${_listed(earlier)}\n'
      'Later modules (each teaches its own topic in depth; leave it to '
      'them):\n${_listed(later)}';
}

/// Each module that a card can belong to, [module] first.
List<String> moduleIds(Plan? plan, Module module) {
  final (earlier, later) = neighboursOf(plan, module);
  return [
    module.id,
    for (final one in [...earlier, ...later]) one.id,
  ];
}

/// Why a card that fits the module [best] is refused; empty when it is not.
String misplacedIn(Plan? plan, Module module, String best) {
  final (earlier, later) = neighboursOf(plan, module);
  if (earlier.any((one) => one.id == best)) {
    return 'duplicates earlier module $best';
  }
  if (later.any((one) => one.id == best)) {
    return 'belongs to later module $best';
  }
  return '';
}

/// What a new card of [module] must not say again: the live cards of it and of
/// the earlier modules, without [skip].
Map<String, CardRecord> cardsUpTo(
  Plan? plan,
  Module module,
  Map<String, CardRecord> cards, [
  Set<String> skip = const {},
]) {
  final mine = {
    module.id,
    for (final one in neighboursOf(plan, module).$1) one.id,
  };
  return {
    for (final MapEntry(key: id, value: card) in cards.entries)
      if (mine.contains(card.module) && !card.isSuspended && !skip.contains(id))
        id: card,
  };
}

/// What a call about the cards of a module is about.
class Scope {
  /// The [module] of a subject, in its [plan].
  const new(this.meta, this.module, this.plan, {this.pins = const []});

  /// The subject.
  final Meta meta;

  /// The module.
  final Module module;

  /// All modules.
  final Plan? plan;

  /// The web pages that the module names itself.
  final List<String> pins;

  /// The goal, the module and the plan around it, as a part of a prompt.
  String get about =>
      "Learner's goal: ${meta.goal}\nSubject: ${meta.title}\n"
      'Module (${module.id}): ${module.title}\n'
      'What it covers: ${module.summary}\n${planAround(plan, module)}';
}
