/// Puts the cards of the SQL lessons into the subject about MySQL.
///
/// The result in the back of each comes from the database, and its quote is
/// checked as that of every card. A card that is there is kept, and one that
/// was taught is never taught again, as that would begin its reviews anew. A
/// card that fails is left out and told, and the others go on.
library;

import 'dart:math';

import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/sql/bank.dart';
import 'package:tutor_server/src/sql/card_spec.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/stored_card.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The subject that gets them.
const sqlSubject = 'mysql-8-for-timed-sql-coding-tests-joins-and';

/// Their module.
const sqlModule = 'sql-lessons';

/// The ids of the cards that are new and of those now taught, and why the
/// others were left out, by their key.
class Seeded {
  /// Nothing yet.
  new();

  /// The new ones.
  final List<String> added = [];

  /// Those taught just now.
  final List<String> taught = [];

  /// Why each of the others was left out.
  final Map<String, String> skipped = {};

  /// As the command line prints it.
  Json toJson() => {'added': added, 'taught': taught, 'skipped': skipped};
}

/// Adds the cards of a concept to [subject].
class CardSeeder {
  /// In [all]; [run] asks the database.
  const new(this.all, this.run, {this.subject = sqlSubject});

  /// The subjects.
  final Curriculum all;

  /// Runs the query of a card.
  final RunQuery run;

  /// The one that gets the cards.
  final String subject;

  /// Adds the cards of [concept]; none is taught, as nobody studied them.
  ///
  /// A concept without cards, and a subject that is not there or not approved,
  /// add nothing.
  Future<Seeded> add(String concept) async {
    final (out, specs) = (Seeded(), sqlBank[concept] ?? const []);
    final have = all.subjects.cards(subject);
    if (all.subjects.plan(subject)?.isApproved != true) return out;
    final ready = <String, CardRecord>{};
    for (final spec in specs) {
      if (have.containsKey(spec.id)) continue;
      try {
        final card = await _record(spec);
        final why = await all.wiki.sourceProblem(spec.id, card);
        if (why == null) {
          ready[spec.id] = card;
          continue;
        }
        out.skipped[spec.key] = 'excerpt check failed: $why';
      } on Object catch (error) {
        out.skipped[spec.key] = '$error';
      }
      all.warn('sql card ${spec.key} skipped: ${out.skipped[spec.key]}');
    }
    _commit(ready, out);
    return out;
  }

  /// Adds the cards of [concept] and teaches them, at [at] if it is given.
  ///
  /// Only for a lesson that really happened.
  Future<Seeded> teach(String concept, {int? at}) async {
    final out = await add(concept);
    final specs = sqlBank[concept] ?? const [];
    if (specs.isEmpty || all.subjects.plan(subject) == null) return out;
    final (cards, taught) = (
      all.subjects.cards(subject),
      all.fold().taughtIds(subject),
    );
    final open = [
      for (final spec in specs)
        if (cards[spec.id] case final card?
            when !card.isSuspended && !taught.contains(spec.id))
          (spec.id, card.module),
    ];
    final held = all.phase.refused(subject, {
      for (final (_, module) in open) module,
    });
    out.taught.addAll([
      for (final (id, module) in open)
        if (!held.contains(module)) id,
    ]);
    final moment = at ?? all.clock();
    all.log.append([
      for (final id in out.taught) all.events.taught((subject, id), moment),
    ]);
    return out;
  }

  /// Adds the cards of every concept; none is taught, as no lesson happened.
  Future<Seeded> addAll() async {
    final out = Seeded();
    for (final concept in sqlBank.keys) {
      final one = await add(concept);
      out.added.addAll(one.added);
      out.skipped.addAll(one.skipped);
    }
    return out;
  }

  Future<CardRecord> _record(SqlCard spec) async => CardRecord(
    module: sqlModule,
    order: 0,
    front: oneLine(spec.front),
    back: oneLine(await spec.back(run)),
    source: spec.source,
    excerpt: spec.excerpt,
    origin: 'seed',
    created: all.clock(),
  );

  /// Writes the [ready] cards that are still missing; the files are read
  /// again, as the database and the pages took their time.
  void _commit(Map<String, CardRecord> ready, Seeded out) {
    final (meta, plan) = (
      all.subjects.meta(subject),
      all.subjects.plan(subject),
    );
    if (meta == null || plan == null) return;
    final found = all.subjects.cards(subject);
    final fresh = {
      for (final MapEntry(:key, :value) in ready.entries)
        if (!found.containsKey(key)) key: value,
    };
    if (fresh.isEmpty) return;
    var module = plan.module(sqlModule);
    if (module == null) {
      module = Module(
        id: sqlModule,
        title: 'SQL lessons',
        summary:
            'Rules and traps from the guided SQL lessons, as prediction cards.',
        status: .ready,
      );
      plan.modules.add(module);
    }
    var order = [
      for (final card in found.values)
        if (card.module == sqlModule) card.order,
    ].fold(0, max);
    for (final card in fresh.values) {
      card.order = ++order;
    }
    found.addAll(fresh);
    try {
      checkCards(
        found,
        {for (final one in plan.modules) one.id: one},
        {...fresh.keys},
      );
    } on CardError catch (error) {
      all.warn('sql cards refused by the deck rules: ${error.message}');
      out.skipped['*'] = 'deck rules: ${error.message}';
      return;
    }
    module.cards = liveCards(found.values, sqlModule);
    all.subjects.commit(subject, meta, Change(plan: plan, cards: found));
    out.added.addAll(fresh.keys);
  }
}
