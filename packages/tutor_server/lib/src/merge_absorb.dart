/// Merges subjects into one of them, whose id, files and history stay.
///
/// An event never changes and names its subject, so the history of an absorbed
/// subject cannot move. [copiedEvents] writes it once more under the id that
/// stays, and the absorbed subject is archived, which hides the first ones.
/// The copies of each device have a device id of their own ([mergedDevice]):
/// a review by a device that taught counts as a drill, so the copies of a phone
/// must not share the id of this PC. A copied review has no `dur_ms`: its
/// minutes were paid once.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/merge_build.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

/// "merg" in hex: how the device ids of copied events start.
const mergedDevicePrefix = '6d657267-';

/// The namespace of addresses, of RFC 4122.
const _namespace = [
  0x6b, 0xa7, 0xb8, 0x11, 0x9d, 0xad, 0x11, 0xd1, //
  0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8,
];

/// The device id of the events of [device] that are copied to [into]: always
/// the same, and shaped as a uuid4, as the app pulls no other ones.
String mergedDevice(String into, String device) {
  final bytes = sha1
      .convert([..._namespace, ...utf8.encode('$into/$device')])
      .bytes
      .sublist(0, 16);
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  final hex = [for (final one in bytes) one.toRadixString(16).padLeft(2, '0')]
      .join();
  return mergedDevicePrefix +
      [
        hex.substring(8, 12),
        hex.substring(12, 16),
        hex.substring(16, 20),
        hex.substring(20),
      ].join('-');
}

/// The modules that no other one requires: with them the plan is done.
List<String> _lastOnes(Plan plan) {
  final required = {for (final module in plan.modules) ...module.requires};
  return [
    for (final module in plan.modules)
      if (!required.contains(module.id)) module.id,
  ];
}

/// [parts] with each need of one of them now naming the modules of [into].
///
/// A need of a whole subject becomes its last modules: on all of [into] the
/// module would wait for itself.
List<SubjectParts> linked(List<SubjectParts> parts, String into) {
  final ends = {for (final part in parts) part.subject: _lastOnes(part.plan)};
  List<String> moved(List<String> refs) => [
    ...{
      for (final ref in refs)
        if (ref.split('/') case [final subject, ...final module])
          if (ends[subject] case final last?)
            for (final one in module.isEmpty ? last : module) '$into/$one'
          else
            ref,
    },
  ];
  return [
    for (final part in parts)
      part.copy(
        plan: copyOfPlan(part.plan, [
          for (final module in part.plan.modules)
            copyOfModule(module)
              ..needs = moved(module.needs)
              ..waiting = moved(module.waiting),
        ]),
      ),
  ];
}

/// The absorbed [parts] without the cards that the one of [into] has too, and
/// those cards.
///
/// Such a twin has the same id, answer and source. The same id on another card
/// stays, and the merge refuses it.
(List<SubjectParts>, Set<CardRef>) withoutTwins(
  List<SubjectParts> parts,
  String into,
) {
  final mine = parts.firstWhere((part) => part.subject == into);
  final known = {for (final one in mine.concepts) (one['name'], one['card'])};
  final gone = <CardRef>{};
  final out = <SubjectParts>[];
  for (final part in parts) {
    final twins = {
      if (!identical(part, mine))
        for (final MapEntry(key: id, value: card) in part.cards.entries)
          if (mine.cards[id] case final kept?
              when kept.back == card.back && kept.source == card.source)
            id,
    };
    gone.addAll([for (final id in twins) (part.subject, id)]);
    out.add(twins.isEmpty ? part : _without(twins, part, known));
  }
  return (out, gone);
}

SubjectParts _without(
  Set<String> twins,
  SubjectParts part,
  Set<(Object?, Object?)> known,
) {
  final cards = {
    for (final MapEntry(key: id, value: card) in part.cards.entries)
      if (!twins.contains(id)) id: card,
  };
  final lost = {for (final id in twins) part.cards[id]!.module};
  int count(Module module) => cards.values
      .where((card) => card.module == module.id && !card.isSuspended)
      .length;
  return part.copy(
    cards: cards,
    plan: copyOfPlan(part.plan, [
      for (final module in part.plan.modules)
        if (lost.contains(module.id))
          copyOfModule(module)..cards = count(module)
        else
          module,
    ]),
    paths: {
      for (final MapEntry(key: id, value: path) in part.paths.entries)
        if (!twins.contains(id)) id: path,
    },
    concepts: [
      for (final one in part.concepts)
        if (!known.contains((one['name'], one['card']))) one,
    ],
  );
}

/// Those of [twins] that have a history in [into]: theirs is not copied.
Set<CardRef> twinsWithHistory(
  Iterable<Json> events,
  String into,
  Set<CardRef> twins,
) {
  final seen = {
    for (final event in events)
      if (event['s'] == into) ?event['c'],
  };
  return {
    for (final twin in twins)
      if (seen.contains(twin.$2)) twin,
  };
}

/// Each event of a card of [absorbed] once more, as one of [into], at its own
/// time, but for the cards of [skip].
///
/// [newId] makes the ids, in order: a reader takes only those above the newest
/// that it has seen, and a later merge writes to the same devices.
List<Json> copiedEvents(
  List<Json> events, {
  required String into,
  required Set<String> absorbed,
  required Set<CardRef> skip,
  required String Function() newId,
}) {
  final workerDevices = workers(events);
  final ids = <Object?, String>{};
  final out = <Json>[];
  for (final event in [...events]..sort(byTime)) {
    final (subject, card) = (event['s'], event['c']);
    if (subject is! String || card is! String) continue;
    if (!absorbed.contains(subject) || skip.contains((subject, card))) continue;
    final copy = {
      ...event,
      'dev': mergedDevice(into, event['dev']! as String),
      'eid': ids[event['eid']] = newId(),
      's': into,
    };
    if (event['k'] == 'review') {
      copy.remove('dur_ms');
      if (isDrill(event, workerDevices)) copy['src'] = 'drill';
    }
    out.add(copy);
  }
  // An undo names the copy of its review; that of no review did nothing.
  return [
    for (final event in out)
      if (event['k'] != 'review_undo')
        event
      else if (ids[event['of']] case final review?)
        {...event, 'of': review},
  ];
}

/// Refuses unless each copied card is in exactly the state that it had.
void checkCopies(
  List<Json> events,
  List<Json> copied, {
  required String into,
  required Set<String> absorbed,
  required Set<CardRef> skip,
}) {
  final after = foldEvents([...events, ...copied]);
  final wrong = [
    for (final MapEntry(key: ref, value: state) in foldEvents(
      events,
    ).cards.entries)
      if (absorbed.contains(ref.$1) &&
          !skip.contains(ref) &&
          _stateOf(after.card(into, ref.$2)) != _stateOf(state))
        '${ref.$1}/${ref.$2}',
  ]..sort(compareByCodePoint);
  if (wrong.isNotEmpty) {
    throw bad(
      'the copied history of ${reprOf(wrong)} does not give the same state',
    );
  }
}

String _stateOf(CardFold fold) => jsonEncode([
  fold.taughtAt, fold.session, fold.fsrsState, //
  fold.memory?.lastReview.millisecondsSinceEpoch,
  [for (final (at, rating) in fold.reviews) '$at $rating'],
  fold.revs, [...fold.flagRevs]..sort(), fold.newAt,
  fold.appGood, fold.unchecked, fold.phone,
]);
