/// Asks the card sources, question paths, scopes and gates of both versions,
/// and compares what they say.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/deck_source.dart';
import 'package:tutor_server/src/gating.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/plan_scope.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/wiki.dart';

import 'fake_curriculum.dart';
import 'subjects.dart';
import 'twin.dart';

Object? _said(Object? Function() ask) {
  try {
    return ask();
  } on RequestError catch (error) {
    printOnFailure('refused: $error');
    return [error.code.word, error.message, error.extra];
  } on CardError catch (error) {
    printOnFailure('refused: $error');
    return ['bad_request', error.message, <String, Object?>{}];
  }
}

/// The same answers as the model of the Python twin.
class _Model {
  final calls = <List<Object?>>[];

  Future<Json> ask(String rules, String prompt, Json form) async {
    calls.add([rules, prompt, form]);
    final listed = pythonJsonDecode(prompt.split('Cards:\n').last);
    final card = (listed! as List<Object?>).first! as Json;
    final id = card['id']! as String;
    if (id.endsWith('2')) {
      return {
        'paths': [
          {'id': 'other', 'opening': 'a'},
        ],
      };
    }
    return {
      'paths': [
        'none',
        {
          'id': id,
          'opening': '  Why\n ${card['front']} ',
          'probes': ['a  b', '', 3, null, 'c', 'd'],
          'misconception': null,
          'correction': 'ż' * 500,
          'hints': 'no list',
          'pass_criterion': card['back'],
          'typed_follow_up': id.endsWith('1') ? false : null,
        },
      ],
    };
  }
}

Curriculum _curriculum(Directory root, int now, _Model model) {
  final none = File('${root.path}/none');
  return Curriculum(
    state: LearnedState(root, keyFile: none, warn: printOnFailure),
    clock: () => now,
    models: modelsOf(model.ask),
    wiki: Wiki.ofUser(Sources.ofUser(warn: printOnFailure)),
    phase: TheoryPhase(file: none, keyFile: none, warn: printOnFailure),
    device: 'pc',
  );
}

Future<Object?> _about(Curriculum all, Store store, String name) async {
  final SubjectSource source;
  try {
    source = sourceFor(store, all, Directory('../..'), name) as SubjectSource;
  } on RequestError catch (error) {
    printOnFailure('refused: $error');
    return [error.code.word, error.message, error.extra];
  }
  final cards = source.cards();
  final ids = [for (final card in cards) card.id];
  // Each answer folds the whole log.
  final step = max(1, ids.length ~/ 6);
  final some = [for (var at = 0; at < ids.length; at += step) ids[at]];
  final plan = all.subjects.plan(name)!;
  final found = all.subjects.cards(name);
  final meta = all.subjects.needMeta(name);
  final skip = ids.firstOrNull ?? '';
  final done = source.done();
  final modules = plan.modules;
  final jump = max(1, modules.length ~/ 4);
  final few = [for (var at = 0; at < modules.length; at += jump) modules[at]];
  final first = modules.first.id;
  final read = {
    'cards': ids,
    'topics': [for (final card in cards) card.topic.title],
    'done': done,
    'waived': source.waived().toList()..sort(compareByCodePoint),
    'next': _said(() => source.pick(null).id),
    'skip': _said(() => source.pick(null, skip: skip).id),
    'picks': [for (final id in some) _said(() => source.pick(id).id)],
    'opened': [
      for (final id in some) _said(() => source.pick(id, opened: first).id),
    ],
    'only': [
      for (final one in few) _said(() => source.pick(null, module: one.id).id),
    ],
    'hold': [
      for (final id in some)
        _said(() {
          source.holdNew(id);
          return null;
        }),
    ],
    'scopes': [for (final one in modules) Scope(meta, one, plan).about],
    'ids': [for (final one in modules) moduleIds(plan, one)],
    'misplaced': [
      for (final one in modules)
        for (final other in modules) misplacedIn(plan, one, other.id),
    ],
    'deck': [
      for (final one in modules)
        [
          ...cardsUpTo(plan, one, found, {skip}).keys,
        ],
    ],
    'raw': [
      for (final MapEntry(key: id, value: card) in found.entries)
        rawCard(id, card),
    ],
    'check': _said(() {
      checkCards(found, {for (final one in modules) one.id: one});
      return null;
    }),
    'listing': deckListing(cards, {...done.keys}),
    'gates': [
      for (final id in some)
        _said(() => pickFromDeck(cards, {...done.keys}, id).id),
    ],
    'gate': _said(() => pickFromDeck(cards, {...done.keys}, null).id),
  };
  Object? marked(String id, {required bool isDone}) => _said(() {
    source.mark(id, 's-1', isDone: isDone);
    return null;
  });
  return {
    ...read,
    'stale': [for (final one in modules) all.paths.stale(name, one.id)],
    'made': [for (final one in modules) await all.paths.write(name, one.id)],
    'paths': [for (final id in ids.take(40)) source.path(id)],
    'marks': [for (final id in ids.take(3)) marked(id, isDone: true)],
    'unmarks': [for (final id in ids.take(1)) marked(id, isDone: false)],
    'new': [
      ...source.master(['a', 'b', 'a'], 'c', 's-1'),
      ...source.master(['b', 'c'], 'c', 's-1'),
    ],
    'mastered': source.mastered(),
    'after': source.done(),
  };
}

/// The subjects of a folder that one Python is asked about: every [of]th one,
/// from number [at] on.
typedef Shard = ({int at, int of});

Future<Json> _answer(Directory root, int now, Shard shard) async {
  final store = Store(root);
  final model = _Model();
  final all = _curriculum(root, now, model);
  List<List<String>> pending() => [
    for (final (subject, module) in all.paths.pending()) [subject, module],
  ];
  final before = pending();
  final names = [...all.subjects.subjects(withArchived: true), 'no-such'];
  final subjects = <String, Object?>{};
  for (var at = shard.at; at < names.length; at += shard.of) {
    subjects[names[at]] = await _about(all, store, names[at]);
  }
  final deck = DeckSource.ofRepo(store, Directory('../..'), environment: {});
  final first = deck.cards().first.id;
  return {
    'subjects': subjects,
    'pending': [before, pending()],
    'calls': model.calls
      ..sort((a, b) => compareByCodePoint(a[1]! as String, b[1]! as String)),
    'progress': [...(store.progress()['cards_done']! as Json).keys]
      ..sort(compareByCodePoint),
    'old': {
      'cards': deck.cards().length,
      'slots': deck.profile.toJson(),
      'next': deck.pick(null).id,
      'skip': deck.pick(null, skip: first).id,
      'picks': [
        for (final card in deck.cards()) _said(() => deck.pick(card.id).id),
      ],
      'gone': _said(() => deck.pick('gone')),
    },
  };
}

/// Compares both on copies of what [fill] writes, in folders of their own
/// under [folder], at the time [now]. Gives what Dart said.
///
/// So many [shards] share the subjects, each with a Python of its own; this
/// call has those of [mine]. All of their Pythons start first, as Dart leaves
/// them no time once it is at work.
Future<String> compareSources(
  Directory folder,
  void Function(Directory) fill,
  int now, {
  int shards = 1,
  List<int> mine = const [0],
}) async {
  final begun = <(Shard, Directory, Future<Object?>)>[];
  for (final at in mine) {
    final own = folder.createTempSync('case');
    final dart = Directory('${own.path}/dart')..createSync();
    final other = Directory('${own.path}/python');
    fill(dart);
    copyFolder(dart, other.path);
    final (:answer) = await startPython('source_twin.py', {
      'root': other.path,
      'now': now,
      'shard': [at, shards],
    });
    begun.add(((at: at, of: shards), dart, answer));
  }
  final said = StringBuffer();
  for (final (shard, root, answer) in begun) {
    final ours = jsonEncode(await _answer(root, now, shard));
    said.write(ours);
    await beside(
      () async =>
          expect(jsonDecode(ours), await answer, reason: 'shard ${shard.at}'),
    );
  }
  return '$said';
}

/// A test with part [mine] of the four of the real subjects.
///
/// Each part is a file of its own: the files of a suite run side by side.
void testRealSubjects(int mine) {
  final real = Directory('${Platform.environment['HOME']}/.local/share/tutor');
  test('the real subjects, part $mine', () async {
    final folder = Directory.systemTemp.createTempSync('tutor_source');
    addTearDown(() => folder.deleteSync(recursive: true));
    await compareSources(
      folder,
      (copy) => copySubjects(real, copy),
      DateTime.now().millisecondsSinceEpoch,
      shards: 4,
      mine: [mine],
    );
  }, skip: real.existsSync() ? false : 'no tutor on this PC');
}
