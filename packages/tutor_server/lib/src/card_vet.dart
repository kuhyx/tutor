/// Written cards in, good cards out: each is checked, judged, and repaired or
/// dropped.
///
/// Every card takes its steps on its own, side by side with the others, so one
/// that needs a repair holds up no other. A card that passed is never judged
/// again.
library;

import 'dart:async';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json, cardProblems;
import 'package:tutor_server/src/card_fit.dart';
import 'package:tutor_server/src/card_judge.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_style.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/draft_prompt.dart';
import 'package:tutor_server/src/fan_out.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/plan_scope.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/quality.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/wiki.dart';

/// How often a card goes back to the model.
const repairRounds = 3;

/// How often a card that is too tall does.
const tallRedrafts = 2;

// The place of a card: the n-th of a job is at the job * 1000 + n.
const _perJob = 1000;

final RegExp _definition = pythonRegExp(
  r'''^\s*what\s+(?:(?:is|are)\s+(?:an?\s+|the\s+)?[\w\s\-'"`]{1,40}|'''
  r'''does\s+(?:an?\s+|the\s+)?[\w\s\-'"`]{1,40}\s+'''
  r'(?:mean|stand\s+for))\?\s*$',
  ignoreCase: true,
);

/// Whether [front] asks only what a word means ("What is a prefix sum?").
bool isDefinitionFront(String front) => _definition.hasMatch(front);

/// What a check kept, in order, and why it dropped the others.
class Vetted {
  /// The cards that passed.
  final Map<String, CardRecord> kept = {};

  /// Why each other one did not.
  final List<String> dropped = [];

  /// How often a card of a card was repaired.
  int rounds = 0;

  /// How often each card was too tall.
  final Map<String, int> tall = {};
}

/// What the cards of one check are held to.
class Batch {
  /// The cards of a module, written from [found].
  const new(
    this.scope,
    this.found, {
    this.taken = const {},
    this.hard = const {},
    this.limit = 12,
    this.isGated = false,
    this.style = '',
    this.banned = const [],
    this.needsLean = false,
  });

  /// The module.
  final Scope scope;

  /// The sources, as they are numbered.
  final List<Source> found;

  /// The ids that no new card may have.
  final Set<String> taken;

  /// The ids that are hard for the learner.
  final Set<String> hard;

  /// The most cards.
  final int limit;

  /// Whether LeetCode is the subject: no card that only asks for a definition.
  final bool isGated;

  /// The style that the learner asked for.
  final String style;

  /// The words that no card may hold.
  final List<String> banned;

  /// Whether the code of each card must be a proof that Lean takes.
  final bool needsLean;

  /// The module as the judge sees it, with the style at the end.
  String get about => withStyle(scope.about, style);
}

/// A stored card as a written one; its source is 0 when it is not in [found].
Json writtenCard(String id, CardRecord card, List<Source> found) => {
  'id': id,
  'front': card.front,
  'back': card.back,
  'mnemonic': card.mnemonic,
  'code': card.code,
  'source': found.indexWhere((one) => one.url == card.source) + 1,
  'excerpt': card.excerpt,
  'requires': [...card.requires],
};

/// Who checks the cards.
class CardVet {
  /// [judge] judges and repairs; [lean] checks proofs.
  const new({
    required this.judge,
    required this.wiki,
    required this.lean,
    required this.clock,
  });

  /// The model.
  final AskModel judge;

  /// The sources.
  final Wiki wiki;

  /// The proofs.
  final LeanCheck lean;

  /// The time in ms.
  final int Function() clock;

  /// Gets what goes to the log of the service.
  void Function(String) get warn => wiki.sources.warn;

  /// The written [item] as a card of [module] with its id, or why it cannot be
  /// one.
  Future<({String id, CardRecord? card, String why})> read(
    Module module,
    Set<String> taken,
    List<Source> found,
    Object? item,
  ) async {
    ({String id, CardRecord? card, String why}) no(String why) =>
        (id: '', card: null, why: why);
    if (item is! Json) return no('not an object');
    final number = item['source'];
    if (number is! int || number < 1 || number > found.length) {
      return no('no such source');
    }
    String text(String name) =>
        item.containsKey(name) ? pythonStrOf(item[name]) : '';
    final prefix = module.prefixes.firstOrNull ?? '';
    final named = textOr(item['id']);
    final base = slugOf(
      named.isEmpty ? textOr(item['front']) : named,
      fallback: 'card',
    );
    final id = slugOf(
      base.startsWith(prefix) ? base : '$prefix$base',
      taken: taken,
    );
    final card = CardRecord(
      module: module.id,
      order: 0,
      front: pythonStrip(text('front')),
      back: pythonStrip(text('back')),
      source: found[number - 1].url,
      excerpt: splitWords(text('excerpt')).join(' '),
      requires: switch (item['requires']) {
        final List<Object?> ids => [for (final one in ids) pythonStrOf(one)],
        _ => [],
      },
      created: clock(),
      mnemonic: splitWords(textOr(item['mnemonic'])).join(' '),
      // The first line of code keeps its indent.
      code: pythonStrip('|${textOr(item['code'])}').substring(1),
    );
    try {
      asDeckCard(id, card, module);
      card.toJson(); // too many bytes are refused here, not at the write
    } on CardError catch (error) {
      warn('drafted card refused: $error');
      return no(error.message);
    } on RequestError catch (error) {
      warn('drafted card refused: $error');
      return no(error.message);
    }
    final why = await wiki.sourceProblem(id, card) ?? '';
    return why.isEmpty ? (id: id, card: card, why: '') : no(why);
  }

  /// Checks [items], with at most [repairRounds] repairs of each card.
  ///
  /// The cards that [failed] names go to their repair at once: a judge who is
  /// asked again would only say the same as before.
  Future<Vetted> check(
    Batch batch,
    List<Object?> items, {
    Map<String, String> failed = const {},
  }) async {
    final run = _Run(this, batch);
    await fanOut([...items.take(batch.limit).indexed], (one) {
      final (at, item) = one;
      return run.card([at], item, {}, failed[_label(item, at)] ?? '');
    });
    return run.done();
  }

  /// [check] for cards that [write] still has to write, one call for each of
  /// [jobs]. A card is checked as soon as it is there.
  Future<Vetted> checkWritten<T>(
    Batch batch,
    List<T> jobs,
    Future<List<Object?>> Function(T job) write,
  ) async {
    final run = _Run(this, batch);
    await fanOut([...jobs.take(batch.limit).indexed], (one) async {
      final (at, job) = one;
      for (final (n, item) in (await write(job)).indexed) {
        await run.card([at * _perJob + n], item, {}, '');
      }
    });
    return run.done();
  }
}

/// What a refused card is called in a repair and in a report.
String _label(Object? item, int at) {
  final id = item is Json ? textOr(item['id']) : '';
  return id.isEmpty ? 'card-$at' : id;
}

/// A card that was looked at: what it is called, and why it fails, if it does.
typedef _Seen = ({String key, String why, CardRecord? card});

int _byPlace(List<int> a, List<int> b) {
  for (var at = 0; at < min(a.length, b.length); at++) {
    if (a[at] != b[at]) return a[at].compareTo(b[at]);
  }
  return a.length.compareTo(b.length);
}

/// One check, shared by its cards.
class _Run {
  new(this.vet, this.batch);

  final CardVet vet;
  final Batch batch;
  final Vetted out = Vetted();
  final _used = <String>{};
  final _kept = <(List<int>, String, CardRecord)>[];
  final _dropped = <(List<int>, String)>[];
  Future<void> _turn = Future.value();

  /// One at a time, so that no two cards get one id. [free] has the id that a
  /// repaired card leaves to one of those in its place.
  Future<({String id, CardRecord? card, String why})> _named(
    Object? item,
    Set<String> free,
  ) async {
    final before = _turn;
    final mine = Completer<void>();
    _turn = mine.future;
    try {
      await before;
      final read = await vet.read(
        batch.scope.module,
        {...batch.taken, ..._used}.difference(free),
        batch.found,
        item,
      );
      if (read.card != null) {
        _used.add(read.id);
        free.remove(read.id);
      }
      return read;
    } finally {
      mine.complete();
    }
  }

  List<Problem> _rules(String id, CardRecord card) {
    final names = namedIn(batch.banned, [
      card.front,
      card.back,
      card.mnemonic,
      card.excerpt,
      card.code,
    ]);
    return [
      ...cardProblems(
        card.front,
        card.back,
        mnemonic: card.mnemonic,
        hard: batch.hard.contains(id),
        requires: card.requires,
      ),
      if (batch.isGated && isDefinitionFront(card.front))
        (
          rule: 'definition',
          why:
              'a bare definition front; name a cue he can see in a statement '
              'or code',
        ),
      if (names.isNotEmpty)
        (
          rule: 'names_tool',
          why:
              'names ${names.join(', ')}: this module names none; ask the '
              'general idea',
        ),
    ];
  }

  // Lean comes before the judge: its error says what to repair.
  Future<_Seen> _look(Object? item, int at, Set<String> free) async {
    final (:id, :card, :why) = await _named(item, free);
    if (card == null) {
      final hint = item is Json ? fitHint(item) : '';
      return (
        key: _label(item, at),
        why: hint.isEmpty ? why : '$why ($hint)',
        card: null,
      );
    }
    final broken = _rules(id, card);
    if (broken.isNotEmpty) {
      return (key: id, why: describeProblems(broken), card: card);
    }
    if (batch.needsLean) {
      final refused = (await vet.lean.check({id: card.code}))[id];
      if (refused != null) return (key: id, why: refused, card: card);
    }
    final said = await judgeCards(vet.judge, batch.about, {
      id: card,
    }, batch.hard);
    return (key: id, why: describeProblems(said[id]!), card: card);
  }

  /// Counts a card that is too tall; whether that was once too often.
  bool _isTooOftenTall(String key, String why) {
    if (!why.contains(kTooTall)) return false;
    final times = out.tall[key] = (out.tall[key] ?? 0) + 1;
    if (times <= tallRedrafts) return false;
    vet.warn('card $key dropped: still $why after $tallRedrafts redrafts');
    return true;
  }

  /// Checks the card at [place]; what comes in its place is one level deeper.
  /// [known] says why it failed before.
  Future<void> card(
    List<int> place,
    Object? item,
    Set<String> free,
    String known,
  ) async {
    final (:key, :why, card: found) = known.isEmpty
        ? await _look(item, place.last, free)
        : (key: _label(item, place.last), why: known, card: null);
    if (why.isEmpty && found != null) {
      _kept.add((place, key, found));
      return;
    }
    final depth = place.length - 1;
    if (_isTooOftenTall(key, why) || depth == repairRounds) {
      _dropped.add((place, '$key: $why'));
      return;
    }
    out.rounds = max(out.rounds, depth + 1);
    final fixed = await repairCards(
      vet.judge,
      batch.about,
      sourceTexts(batch.found),
      {key: (item, why)},
    );
    if (fixed.isEmpty) {
      _dropped.add((place, '$key: $why'));
      return;
    }
    final back = {key};
    await fanOut([...fixed.indexed], (one) {
      final (at, next) = one;
      return card([...place, at], next, back, '');
    });
  }

  Vetted done() {
    _kept.sort((a, b) => _byPlace(a.$1, b.$1));
    _dropped.sort((a, b) => _byPlace(a.$1, b.$1));
    for (final (at, (_, id, card)) in _kept.indexed) {
      if (at < batch.limit) {
        out.kept[id] = card;
      } else {
        out.dropped.add("$id: over the module's ${batch.limit} cards");
      }
    }
    out.dropped.addAll([for (final (_, why) in _dropped) why]);
    return out;
  }
}
