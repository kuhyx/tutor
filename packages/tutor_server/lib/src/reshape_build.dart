/// An approved subject cut into other modules; its cards and history stay.
/// Nothing is written here.
///
/// The shape, a JSON file:
///
///     {"notes": "...",
///      "profile": {"card_style": "...", "max_cards": 30},
///      "modules": [{"id": "...", "title": "...", "summary": "...",
///                   "requires": ["..."], "pins": ["https://..."],
///                   "cards": ["<card id>", ...],
///                   "style": {"never_name": ["..."]}}, ...]}
///
/// `modules` is the whole new plan, in the order of teaching. `cards` names the
/// live cards that move into the module, after those it has. A card that nobody
/// names stays where it is, and a module that goes must have given its cards
/// away. An id of a card never changes and no card goes, as the log names
/// them. `profile` is laid over the stored one, `style` becomes the style of
/// the module, and `pins` its pages.
///
/// The status of a module follows from its cards alone. One that the copy
/// finished opens when it is unlocked; one with cards still to come is
/// `generating`; one with none is `locked`, and is drafted just in time.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/web_pages.dart';

/// What a drafted copy adds: its new cards, and the modules it finished.
class DraftedCards {
  /// Nothing.
  const new none() : cards = const {}, done = const {};

  /// Those of [subject] in the store [copy] that are not in [live].
  factory of(SubjectStore copy, String subject, Set<String> live) {
    final plan = copy.plan(subject);
    if (plan == null) throw bad('the copy has no plan for $subject');
    final cards = {
      for (final MapEntry(key: id, value: card) in copy.cards(subject).entries)
        if (!live.contains(id)) id: card,
    };
    final drafted = {for (final card in cards.values) card.module};
    return DraftedCards._(cards, {
      for (final module in plan.modules)
        if (const {
              ModuleStatus.locked,
              ModuleStatus.ready,
              ModuleStatus.mastered,
            }.contains(module.status) &&
            drafted.contains(module.id))
          module.id,
    });
  }

  const new _(this.cards, this.done);

  /// The new cards by id.
  final Map<String, CardRecord> cards;

  /// The ids of the modules that have all their cards.
  final Set<String> done;
}

/// The new parts of a subject.
class ReshapedSubject {
  const new _({
    required this.plan,
    required this.cards,
    required this.profile,
    required this.pins,
    required this.moved,
    required this.added,
  });

  /// The new plan.
  final Plan plan;

  /// Every card.
  final Map<String, CardRecord> cards;

  /// The teaching profile.
  final Json profile;

  /// The pages of each module.
  final Map<String, List<String>> pins;

  /// The cards that have another module now.
  final List<String> moved;

  /// The cards that came from the copy.
  final List<String> added;
}

List<Object?> _listIn(Json row, String key) => switch (row[key]) {
  null => const [],
  final List<Object?> list => list,
  _ => throw bad('${row['id']}: $key must be a list'),
};

List<Object?> _rowsOf(Json shape) {
  final rows = shape['modules'];
  if (rows is! List<Object?> || rows.isEmpty) {
    throw bad('the plan file needs a modules list');
  }
  final ids = {
    for (final row in rows)
      if (row is Json) row['id'] else null,
  };
  if (ids.length != rows.length) {
    throw bad('a module id is in the plan file twice');
  }
  return rows;
}

/// The new modules; each one requires only earlier ones.
List<Module> _modulesOf(List<Object?> rows) {
  final modules = <Module>[];
  for (final row in rows) {
    final module = Module.fromJson(row, isClient: true);
    final early = {for (final one in modules) one.id};
    final late = {...module.requires}.difference(early).toList()
      ..sort(compareByCodePoint);
    if (late.isNotEmpty) {
      throw bad('${module.id} requires ${reprOf(late)}, not an earlier module');
    }
    modules.add(module);
  }
  return modules;
}

/// The new module of each card that [rows] name, in the order of their names.
Map<String, String> _homesOf(List<Json> rows, Map<String, CardRecord> live) {
  final homes = <String, String>{};
  for (final row in rows) {
    final module = row['id']! as String;
    for (final id in _listIn(row, 'cards')) {
      if (id is! String || !live.containsKey(id)) {
        throw bad('$module: $id is not a card of the subject');
      }
      if (homes.containsKey(id)) throw bad('$module: $id is listed twice');
      homes[id] = module;
    }
  }
  final kept = {for (final row in rows) row['id']};
  final lost = [
    for (final MapEntry(key: id, value: card) in live.entries)
      if (!homes.containsKey(id) && !kept.contains(card.module)) id,
  ];
  if (lost.isNotEmpty) {
    throw bad('cards of a module that goes, moved nowhere: ${lost.join(', ')}');
  }
  return homes;
}

/// All cards in their modules: those there, those that [moved], then [added].
Map<String, CardRecord> _placed(
  Map<String, CardRecord> live,
  Map<String, String> homes,
  List<String> moved,
  Map<String, CardRecord> added,
) {
  final leaving = {...moved};
  final staying =
      [
        for (final (at, id) in live.keys.indexed)
          if (!leaving.contains(id)) (live[id]!.order, at, id),
      ]..sort((one, other) {
        final order = one.$1.compareTo(other.$1);
        return order != 0 ? order : one.$2.compareTo(other.$2);
      });
  final coming = homes.keys.where(leaving.contains);
  final counts = <String, int>{};
  final cards = <String, CardRecord>{};
  for (final id in [
    for (final (_, _, id) in staying) id,
    ...coming,
    ...added.keys,
  ]) {
    final card = CardRecord.fromJson((live[id] ?? added[id]!).toJson());
    final module = homes[id] ?? card.module;
    cards[id] = card
      ..module = module
      ..order = counts.update(module, (count) => count + 1, ifAbsent: () => 1);
  }
  return cards;
}

/// The rules of the deck on each card, and the excerpt of each [added] one.
Future<void> _check(
  Curriculum all,
  Plan plan,
  Map<String, CardRecord> cards,
  List<String> added,
) async {
  try {
    checkCards(
      cards,
      {for (final module in plan.modules) module.id: module},
      {...added},
    );
  } on CardError catch (error) {
    throw bad('the new shape breaks a card rule: ${error.message}');
  }
  for (final id in added) {
    final why = await all.wiki.sourceProblem(id, cards[id]!);
    if (why != null) throw bad('$id: $why');
  }
}

/// The status and the number of cards of each module, then what they unlock.
void _settle(
  Curriculum all,
  String subject,
  Plan plan,
  Map<String, CardRecord> cards,
  Set<String> done,
) {
  for (final module in plan.modules) {
    final count = liveCards(cards.values, module.id);
    module
      ..cards = count
      ..isPregenerated = count > 0
      ..status = done.contains(module.id) || count == 0 ? .locked : .generating;
  }
  final view = View(subject, plan, cards);
  final fold = all.fold();
  advanceStatuses(view, fold); // Opens what is unlocked.
  advanceStatuses(view, fold); // Masters what he has reviewed.
}

/// [subject] of [all] in the new [shape], with the cards of a copy; refuses a
/// shape that is wrong.
Future<ReshapedSubject> reshapedSubject(
  Curriculum all,
  String subject,
  Json shape, [
  DraftedCards extra = const DraftedCards.none(),
]) async {
  final old = all.subjects.plan(subject);
  final live = all.subjects.cards(subject);
  if (old == null || !old.isApproved) {
    throw bad('$subject has no approved plan');
  }
  final busy = [
    for (final module in old.modules)
      if (module.status == .generating) module.id,
  ];
  if (busy.isNotEmpty) {
    throw bad(
      'cards are being drafted for ${busy.join(', ')}; run it again after',
    );
  }
  final raw = _rowsOf(shape);
  final modules = _modulesOf(raw);
  final rows = raw.cast<Json>();
  final homes = _homesOf(rows, live);
  final moved = [
    for (final MapEntry(key: id, value: card) in live.entries)
      if (homes[id] case final home? when home != card.module) id,
  ];
  final cards = _placed(live, homes, moved, extra.cards);
  final plan = Plan(
    rev: old.rev + 1,
    isApproved: true,
    notes: switch (shape['notes']) {
      final String notes when notes.isNotEmpty => notes,
      _ => old.notes,
    },
    modules: modules,
    history: old.history,
  );
  final added = [...extra.cards.keys];
  await _check(all, plan, cards, added);
  _settle(all, subject, plan, cards, extra.done);
  planJson(plan); // The limit of bytes, before anything is written.
  return ReshapedSubject._(
    plan: plan,
    cards: cards,
    profile: {
      ...?all.subjects.profile(subject),
      if (shape['profile'] case final Json laid) ...laid,
      'module_style': {
        for (final row in rows)
          if (row['style'] case final Json style) row['id']! as String: style,
      },
    },
    pins: {
      for (final row in rows)
        if (_listIn(row, 'pins') case final pages when pages.isNotEmpty)
          row['id']! as String: pinnedIn(pages.join(' ')),
    },
    moved: moved,
    added: added,
  );
}
