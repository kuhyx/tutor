/// The edits of one card: by kuhy in the Editor, and by the tutor.
///
/// Each edit passes the rules of the deck, the card rules and the check of its
/// excerpt. A refusal is `edit_refused` with the reason, and writes nothing.
///
/// The page of a card is read before the write. As others may write meanwhile,
/// an edit is made twice: once for the checks, and again from the files for
/// the write, with nothing async in between.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json, cardProblems;
import 'package:tutor_server/src/card_judge.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/card_visual.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_scope.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/quality.dart';
import 'package:tutor_server/src/quote.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/web_address.dart';

/// So many live cards a module keeps when one is removed.
const fewestLive = 3;

const _fields = ['front', 'back', 'source', 'excerpt'];

/// A card that the tutor proposes.
class CardDraft {
  /// For the [topic], the id or the title of a module.
  const new({
    required this.topic,
    required this.front,
    required this.back,
    required this.source,
    this.quote = '',
    this.isBuilt = false,
    this.origin = '',
  });

  /// The id or the title of its module.
  final String topic;

  /// The question.
  final String front;

  /// The answer.
  final String back;

  /// The address of its page.
  final String source;

  /// Words of the sentence that supports it.
  final String quote;

  /// Code made it from a fixed list, so the card rules do not hold for it.
  final bool isBuilt;

  /// What made it, as `rework:{slug}`.
  final String origin;
}

/// Edits cards.
class CardEditor {
  /// Of the subjects of [all].
  const new(this.all);

  /// The subjects.
  final Curriculum all;

  /// The parts of [subject] that an edit works on.
  Staged open(String subject) => (
    meta: all.subjects.needMeta(subject),
    plan: all.subjects.plan(subject) ?? (throw refusal('$subject has no plan')),
    cards: all.subjects.cards(subject),
  );

  CardRecord _card(String subject, String id) =>
      all.subjects.cards(subject)[id] ??
      (throw refusal('unknown card ${reprOf(id)} in $subject'));

  /// Writes the plan and the cards of [staged].
  void commit(String subject, Staged staged) => all.subjects.commit(
    subject,
    staged.meta,
    Change(plan: staged.plan, cards: staged.cards),
  );

  /// Checks that the pages say what the cards [ids] of [cards] quote.
  Future<void> checkPages(
    Map<String, CardRecord> cards,
    Iterable<String> ids,
  ) async {
    for (final id in ids) {
      final card = cards[id]!;
      final why = await all.wiki.sourceProblem(id, card);
      if (why == null) continue;
      throw refusal('excerpt check failed for ${card.source}: $why');
    }
  }

  /// Refuses a card of [module] that breaks a card rule.
  ///
  /// The judge only reads what passes the checks by code.
  Future<void> checkRules(
    String subject,
    String module, {
    required String front,
    required String back,
    String mnemonic = '',
  }) async {
    final plan = all.subjects.plan(subject);
    final found = plan?.module(module);
    if (found == null) return; // refused later, with a message of its own
    var broken = cardProblems(front, back, mnemonic: mnemonic);
    if (broken.isEmpty) {
      final scope = Scope(all.subjects.needMeta(subject), found, plan);
      final card = CardRecord(
        module: module,
        order: 0,
        front: front,
        back: back,
        source: '',
        excerpt: '',
        mnemonic: mnemonic,
      );
      final said = await judgeCards(all.models.repeat, scope.about, {
        'card': card,
      }, const {});
      broken = said['card']!;
    }
    if (broken.isEmpty) return;
    throw refusal('the card breaks a card rule (${describeProblems(broken)})');
  }

  /// The card of [body] with its id, in the files as they are now.
  (Staged, String) _stage(Json body, List<String> requires) {
    final subject = body['subject']! as String;
    final given = body['card'] as String?;
    final meta = all.subjects.needMeta(subject);
    final plan = all.subjects.plan(subject);
    final module = plan?.module(_word(body, 'module'));
    if (plan == null || module == null) {
      throw refusal('unknown module ${reprOf(body['module'])}');
    }
    final cards = all.subjects.cards(subject);
    final old = given == null ? null : cards[given];
    if (old != null && old.module != module.id) {
      throw refusal(
        '$given belongs to ${old.module}; cards never move modules',
      );
    }
    final [front, back, source, excerpt] = [
      for (final name in _fields) oneLine(body[name]! as String),
    ];
    final orders = [
      for (final card in cards.values)
        if (card.module == module.id) card.order,
    ];
    final card =
        old ??
              CardRecord(
                module: module.id,
                order: orders.fold(0, max) + 1,
                front: front,
                back: back,
                source: source,
                excerpt: excerpt,
                rev: 0,
                created: all.clock(),
              )
          ..front = front
          ..back = back
          ..source = source
          ..excerpt = excerpt
          ..requires = requires
          ..rev += 1
          ..origin = 'edited';
    _setOptional(card, body);
    if (body['visual'] case final Object drawing) {
      final (found, wrong) = checkVisual(drawing, warn: all.warn);
      if (wrong.isNotEmpty) {
        throw refusal('the drawing was refused: ${wrong.join('; ')}');
      }
      card.visual = found;
    }
    card.toJson(); // over the budget: refused before anything is written
    if (old == null) module.cards++;
    final id = given ?? newCardId(module, front, cards);
    cards[id] = card;
    return ((meta: meta, plan: plan, cards: cards), id);
  }

  // What the body leaves out stays: an old Editor does not know these fields.
  void _setOptional(CardRecord card, Json body) {
    final aid = body['mnemonic'];
    if (aid is! String?) throw bad('mnemonic must be a string');
    if (aid != null) card.mnemonic = oneLine(aid);
    if (body.containsKey('code')) card.code = codeField(body['code']);
  }

  static String _word(Json body, String name) =>
      body.containsKey(name) ? pythonStrOf(body[name]) : '';

  void _checkFit(Json body) {
    final old = switch (body['card']) {
      final String id => all.subjects.cards(body['subject']! as String)[id],
      _ => null,
    };
    final [front, back, source, excerpt] = [
      for (final name in _fields) oneLine(body[name]! as String),
    ];
    final card = CardRecord(
      module: '',
      order: 0,
      front: front,
      back: back,
      source: source,
      excerpt: excerpt,
      mnemonic: old?.mnemonic ?? '',
      code: old?.code ?? '',
    );
    _setOptional(card, body);
    if (card.measure().error case final why?) throw refusal(why);
  }

  /// Saves the card of [body]; gives its id and `rev`.
  ///
  /// Without [isJudged] the card rules do not hold.
  Future<Json> edit(Json body, {bool isJudged = true}) async {
    bool isId(Object? value) => value is String && isSlug(value);
    if (!isId(body['subject']) ||
        !(body['card'] == null || isId(body['card']))) {
      throw bad(
        'subject and card must be ids (card may be null for a new '
        'one)',
      );
    }
    if (!_fields.every((name) => body[name] is String)) {
      throw bad('${_fields.join(', ')} must all be strings');
    }
    final requires = idList(
      body.containsKey('requires') ? body['requires'] : const <Object?>[],
      'requires',
    );
    _checkFit(body);
    final subject = body['subject']! as String;
    if (isJudged) {
      final old = all.subjects.cards(subject)[body['card']];
      await checkRules(
        subject,
        _word(body, 'module'),
        front: oneLine(body['front']! as String),
        back: oneLine(body['back']! as String),
        mnemonic: switch (body['mnemonic']) {
          final String aid => aid,
          _ => old?.mnemonic ?? '',
        },
      );
    }
    final (tried, name) = _stage(body, requires);
    checkStaged(tried, [name]);
    await checkPages(tried.cards, [name]);
    final (staged, id) = _stage(body, requires);
    checkStaged(staged, [id]);
    commit(subject, staged);
    return {'card': id, 'rev': staged.cards[id]!.rev};
  }

  Json _body(String subject, String id, CardRecord card) => {
    'subject': subject,
    'card': id,
    'module': card.module,
    'front': card.front,
    'back': card.back,
    'source': card.source,
    'excerpt': card.excerpt,
    'requires': card.requires,
  };

  /// Gives the card [id] a new [front], [back] or [source]; what is empty
  /// stays. Code quotes the excerpt from a new page, by the words [quote].
  Future<CardRecord> rewrite(
    String subject,
    String id, {
    String front = '',
    String back = '',
    String source = '',
    String quote = '',
  }) async {
    final old = _card(subject, id);
    String or(String text, String otherwise) => text.isEmpty ? otherwise : text;
    final ask = or(oneLine(front), old.front);
    final answer = or(oneLine(back), old.back);
    final url = or(pythonStrip(source), old.source);
    if (ask == old.front && answer == old.back && url == old.source) {
      throw refusal('the edit of $id changes nothing');
    }
    await edit({
      ..._body(subject, id, old),
      'front': ask,
      'back': answer,
      'source': url,
      if (url != old.source) 'excerpt': await quoted(url, ask, answer, quote),
    });
    return _card(subject, id);
  }

  /// Sets the memory aid of the card [id]; an empty [text] clears it.
  Future<CardRecord> setMnemonic(String subject, String id, String text) async {
    final old = _card(subject, id);
    final aid = oneLine(text);
    if (aid == old.mnemonic) {
      throw refusal('the mnemonic of $id is already that');
    }
    await edit({..._body(subject, id, old), 'mnemonic': aid});
    return _card(subject, id);
  }

  /// Gives each card of [drawings] its drawing; an empty one clears it. Its
  /// `rev` stays: a flag on the card is about its text.
  Map<String, CardRecord> draw(String subject, Map<String, Object?> drawings) {
    final checked = <String, Json>{};
    for (final MapEntry(key: id, value: raw) in drawings.entries) {
      final (found, wrong) = checkVisual(raw, warn: all.warn);
      if (wrong.isNotEmpty) {
        throw refusal('the drawing of $id was refused: ${wrong.join('; ')}');
      }
      checked[id] = found;
    }
    final meta = all.subjects.needMeta(subject);
    final cards = all.subjects.cards(subject);
    for (final MapEntry(key: id, value: drawing) in checked.entries) {
      (cards[id] ?? (throw refusal('unknown card ${reprOf(id)} in $subject')))
              .visual =
          drawing;
    }
    all.subjects.commit(subject, meta, Change(cards: cards));
    return {for (final id in checked.keys) id: cards[id]!};
  }

  Future<String> _page(String url) async {
    final address = WebAddress.of(url);
    if (address.scheme != 'https' || address.host == null) {
      throw refusal('source must be an https URL, not ${reprOf(url)}');
    }
    await all.wiki.tryReseed(url);
    try {
      return await all.sources.pageText(url);
    } on FetchError catch (error) {
      throw refusal('cannot read $url: $error');
    } on IOException catch (error) {
      throw refusal('cannot read $url: $error');
    }
  }

  /// The sentence of the page [url] that supports the card.
  Future<String> quoted(
    String url,
    String front,
    String back,
    String hint,
  ) async =>
      supportingQuote(await _page(url), back, front: front, hint: hint) ??
      (throw refusal('no sentence of $url supports that answer'));

  /// Makes a card of [draft]; gives its id and the card.
  Future<(String, CardRecord)> add(String subject, CardDraft draft) async {
    final module = moduleNamed(open(subject).plan, draft.topic);
    final source = pythonStrip(draft.source);
    final made = await edit({
      'subject': subject,
      'card': null,
      'module': module.id,
      'front': draft.front,
      'back': draft.back,
      'source': source,
      'excerpt': await quoted(source, draft.front, draft.back, draft.quote),
      'requires': const <Object?>[],
    }, isJudged: !draft.isBuilt);
    final id = made['card']! as String;
    final meta = all.subjects.needMeta(subject);
    final cards = all.subjects.cards(subject);
    cards[id]!.tutor = {
      'added': all.clock(),
      if (draft.origin.isNotEmpty) 'source': draft.origin,
    };
    all.subjects.commit(subject, meta, Change(cards: cards));
    return (id, cards[id]!);
  }

  /// Takes the cards [ids] of one module off, in one write; none is deleted.
  ///
  /// The mark on each says who did it ([byTutor] or kuhy in the Editor) and
  /// which cards required it, so that it can come back exactly.
  List<CardRecord> removeAll(
    String subject,
    List<String> ids, {
    bool byTutor = true,
  }) {
    final staged = open(subject);
    final cards = staged.cards;
    for (final id in ids) {
      final card =
          cards[id] ??
          (throw refusal('unknown card ${reprOf(id)} in $subject'));
      if (card.isSuspended) throw refusal('$id is already removed');
    }
    final module = cards[ids.first]!.module;
    final left = liveCards(cards.values, module) - ids.length;
    if (left < fewestLive) {
      final what = ids.length == 1 ? ids.first : '${ids.length} cards';
      throw refusal(
        'removing $what would leave module $module with $left live cards; it '
        'needs at least $fewestLive live cards',
      );
    }
    for (final id in ids) {
      final was = placesOf(id, cards);
      for (final other in cards.values) {
        other.requires = [...other.requires.where((one) => one != id)];
      }
      final card = cards[id]!..isSuspended = true;
      card.tutor = {
        ...card.tutor,
        byTutor ? 'removed' : 'editor_removed': all.clock(),
        'requires_of': was,
      };
    }
    staged.plan.module(module)?.cards = left;
    commit(subject, staged);
    return [for (final id in ids) cards[id]!];
  }
}
