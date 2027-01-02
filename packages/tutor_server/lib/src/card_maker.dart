/// The cards of a module that has just opened.
///
/// The pages that the learner named come first, then articles of Wikipedia. The
/// model writes only from pages that are on topic, and a card stays only when
/// it passes every check. Without one good card the module has failed, with the
/// reason; one that already has cards stays ready.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_style.dart';
import 'package:tutor_server/src/card_vet.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/draft_prompt.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/lessons.dart';
import 'package:tutor_server/src/outline.dart';
import 'package:tutor_server/src/plan_scope.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/relevance.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/source_judge.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_problems.dart';
import 'package:tutor_server/src/web_pages.dart';
import 'package:tutor_server/src/wiki.dart';

/// So many cards at most for a module.
const usualMost = 12;

const _fewestSources = 2;
const _mostSources = 3;

/// What a module got: cards, or why there are none.
typedef Made = ({
  Map<String, CardRecord> cards,
  String? error,
  ErrorKind? kind,
});

/// Writes the cards of modules.
class CardMaker {
  /// For the subjects of [all].
  new({
    required this.all,
    required this.lean,
    required this.lessons,
    required this.problems,
  });

  /// The subjects.
  final Curriculum all;

  /// The proofs.
  final LeanCheck lean;

  /// What the post-mortems taught.
  final Lessons lessons;

  /// The problems of LeetCode.
  final UnitProblems problems;

  /// Who checks the cards.
  late final CardVet vet = CardVet(
    judge: all.models.draft,
    wiki: all.wiki,
    lean: lean,
    clock: all.clock,
  );

  /// The pages that the learner named and that fit the module; null when none
  /// does, as for a module that the planner added.
  Future<List<Source>?> _pinned(Scope scope, List<String> urls) async {
    final pages = await fetchPages(all.sources, urls);
    final chosen = await pickSources(
      all.models.draft,
      scope,
      pages,
      _mostSources,
      view: (page) => page,
    );
    if (chosen.isNotEmpty) return [...chosen.map(clippedPage)];
    all.warn(
      'none of the ${pages.length} pinned page(s) covers ${scope.module.id}: '
      'searching the wiki',
    );
    return null;
  }

  /// The pages on topic, or a [FetchError] that says why there are none.
  Future<List<Source>> sourcesFor(Scope scope) async {
    final module = scope.module;
    final urls = scope.pins.isEmpty ? pinnedIn(scope.meta.goal) : scope.pins;
    if (urls.isNotEmpty) {
      try {
        if (await _pinned(scope, urls) case final found?) return found;
      } on RequestError catch (error) {
        // Only the fetch of the pages refuses a request.
        if (error.code != .badRequest) rethrow;
        all.warn('pinned page fetch failed: ${error.message}');
        throw FetchError(error.message);
      }
    }
    final titles = await proposeTitles(all.models.draft, scope);
    final List<WikiPage> pages;
    try {
      pages = await all.wiki.candidates(
        [module.title, ...titles],
        [module.title, searchOf(module)],
      );
    } on Exception catch (error) {
      if (error is! IOException &&
          error is! FetchError &&
          error is! FormatException) {
        rethrow;
      }
      all.warn('source search failed: $error');
      throw FetchError('source search failed: $error');
    }
    final chosen = await pickSources(
      all.models.draft,
      scope,
      shortlist(pages, focusOf(scope.meta, module)),
      _mostSources,
      view: (page) => (url: page.url, title: page.title, text: page.text),
    );
    if (chosen.length >= _fewestSources) {
      return [...chosen.map(all.wiki.seed)];
    }
    throw FetchError(
      'found ${chosen.length} on-topic source(s) of ${pages.length}, need '
      '$_fewestSources',
    );
  }

  Future<Vetted> _write(Scope scope, Batch batch, String text, Json profile) =>
      planCards(
        all.models.draft,
        draftRules(batch.limit, many: profile.containsKey('max_cards')),
        text,
        batch.limit,
        planner: all.models.outline,
      ).then((plan) => vet.checkWritten(batch, plan.outline, plan.write));

  Future<Made> _make(String subject, Module module) async {
    final subjects = all.subjects;
    final scope = Scope(
      subjects.needMeta(subject),
      module,
      subjects.plan(subject),
      pins: modulePins(subjects.folder(subject), module.id),
    );
    final existing = subjects.cards(subject);
    final found = await sourcesFor(scope);
    final profile = profileOfModule(subjects.profile(subject), module.id);
    final text = withStyle(
      withLessons(draftQuestion(scope, existing, found), lessons.text(subject)),
      cardStyle(profile),
    );
    final isGated = gatedSubjects.contains(subject);
    final batch = Batch(
      scope,
      found,
      taken: {...existing.keys},
      limit: isGated ? gatedMost : cardLimit(profile, usualMost),
      isGated: isGated,
      style: cardStyle(profile),
      banned: bannedWords(profile),
      needsLean: wantsLean(profile),
    );
    Json? report;
    final Vetted vetted;
    if (isGated) {
      final draft = await draftForProblems(
        all.models.draft,
        problems.of(subject, module.id),
        text,
      );
      report = draft.report;
      vetted = await vet.check(batch, draft.cards);
    } else {
      vetted = await _write(scope, batch, text, profile);
    }
    final gated = await gateCards(
      all.models.draft,
      scope,
      vetted.kept,
      titles: {for (final source in found) source.url: source.title},
      known: cardsUpTo(scope.plan, module, existing),
    );
    if (report != null) {
      CoverageReports(subjects).save(
        subject,
        module.id,
        report,
        [...gated.kept.keys]..sort(compareByCodePoint),
      );
    }
    if (gated.kept.isNotEmpty) {
      return (
        cards: _settled(module, existing, gated.kept),
        error: null,
        kind: null,
      );
    }
    final why = [...vetted.dropped, ...gated.problems].take(3).join('; ');
    return (
      cards: const <String, CardRecord>{},
      error: 'no card passed the checks${why.isEmpty ? '' : ' ($why)'}',
      kind: ErrorKind.tooFewCards,
    );
  }

  /// [kept] after the last card of [module]; each requires only earlier ones.
  static Map<String, CardRecord> _settled(
    Module module,
    Map<String, CardRecord> existing,
    Map<String, CardRecord> kept,
  ) {
    final live = {
      for (final MapEntry(key: id, value: card) in existing.entries)
        if (!card.isSuspended) id,
    };
    final orders = [
      for (final card in existing.values)
        if (card.module == module.id) card.order,
    ];
    var order = orders.isEmpty ? 0 : orders.reduce(max);
    for (final MapEntry(key: id, value: card) in kept.entries) {
      card
        ..order = ++order
        ..requires = [...card.requires.where(live.contains)];
      live.add(id);
    }
    return kept;
  }

  Future<Made> _tried(String subject, Module module) async {
    Made no(String why, ErrorKind kind) =>
        (cards: const <String, CardRecord>{}, error: why, kind: kind);
    try {
      return await _make(subject, module);
    } on FetchError catch (error) {
      all.warn('no sources for $subject/${module.id}: $error');
      return no(error.message, .sourcesMissing);
    } on RequestError catch (error) {
      all.warn('card drafting failed: ${error.message}');
      return no(error.message, errorKindOf(error));
    }
  }

  /// Writes the cards of a module that waits for them (`generating`); gives its
  /// new status.
  Future<Json> generate(String subject, String id) async {
    final subjects = all.subjects;
    final asked = subjects.plan(subject)?.module(id);
    if (asked == null || asked.status != .generating) {
      return {'module': id, 'status': asked?.status.name};
    }
    final (cards: kept, :error, :kind) = await _tried(subject, asked);
    // The files again: others may have changed them meanwhile. From here to
    // the write nothing is async.
    final meta = subjects.needMeta(subject);
    final plan = subjects.plan(subject);
    final module = plan?.module(id);
    if (plan == null || module == null || module.status != .generating) {
      return {'module': id, 'status': null};
    }
    final cards = {...subjects.cards(subject), ...kept};
    final reports = CoverageReports(subjects);
    final gone = gatedSubjects.contains(subject) && kept.isNotEmpty
        ? staleCards(cards, id, reports.of(subject, id), {
            ...all.fold().taughtIds(subject),
            ...kept.keys,
          })
        : const <String>[];
    for (final one in gone) {
      cards[one]!.isSuspended = true;
    }
    final count = liveCards(cards.values, id);
    module.status = error != null && count == 0 ? .failed : .ready;
    if (module.status == .ready && module.isPregenerated) {
      if (isUnlocked(View(subject, plan, cards), module, all.fold())) {
        module.isPregenerated = false;
      } else {
        module.status = .locked; // written ahead: it waits for its turn
      }
    }
    final hasFailed = module.status == .failed;
    module
      ..error = hasFailed ? error : null
      ..errorKind = hasFailed ? kind?.wire : null
      ..cards = count;
    subjects.commit(subject, meta, Change(plan: plan, cards: cards));
    if (gone.isNotEmpty) reports.addStale(subject, id, gone);
    return {
      'module': id,
      'status': module.status.name,
      'cards': count,
      'error': error,
      'error_kind': kind?.wire,
    };
  }
}
