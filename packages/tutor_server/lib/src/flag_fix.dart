/// Fixes a flagged card at once, from what he wrote with the flag.
///
/// The model sees the card, its flags and its module, and answers with a new
/// text, cards to teach before it, cards that it should require, or a module or
/// a subject to learn first. In order: each proof has to pass Lean; a flag that
/// came meanwhile joins the fix; then the modules, the new cards and the card
/// itself are written. Its `rev` goes up, and that clears its flags.
///
/// A refusal goes back to the model. New cards of a refused try stay, as the
/// next try sees them. The caller runs one fix at a time for each module.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/card_splitter.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/card_style.dart';
import 'package:tutor_server/src/flag_asks.dart';
import 'package:tutor_server/src/flag_scan.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

const _mostTries = 4;
const _mostBefore = 12;
const _mostRows = 200;

final Json _form = objectForm({
  'front': textForm,
  'back': textForm,
  'code': textForm,
  'source': textForm,
  'quote': textForm,
  'before': listForm(
    objectForm({
      'front': textForm,
      'back': textForm,
      'code': textForm,
      'source': textForm,
      'quote': textForm,
    }),
  ),
  'requires': listForm(textForm),
  'note': textForm,
  ...askForms,
});

const _rules =
    'You fix one flashcard that the learner flagged. Do what every flag '
    'reason asks; the learner wrote them in a hurry, read them generously.\n'
    '\n'
    'Answer with:\n'
    '- `front`, `back`: the card\'s new question and its exact answer ("" '
    'keeps the old text). One question per card; the back answers exactly '
    'the front.\n'
    "- `code`: the card's code (a Lean 4 proof when the subject checks "
    'Lean); "" keeps the old code. A proof states the card\'s own claim in '
    'Lean and proves it with Mathlib, no `sorry`; a new front needs a '
    'matching proof.\n'
    '- `source`, `quote`: "" keeps the card\'s page. A new page: its URL in '
    '`source`, a few words of its sentence that supports the answer in '
    '`quote`.\n'
    '- `before`: 0-12 NEW cards the learner must learn before this one, e.g. '
    'a symbol or term the flag says he does not know (each: front, back, '
    'code, source "" for the card\'s own page, quote: a few words of the '
    "page's sentence that supports the answer). Never a card the module "
    'already has. Small atomic cards are the goal: one fact per card. Add as '
    'many as the learner needs; many small cards beat one big card. When the '
    'flagged card holds more than one fact, keep one on it and move the rest '
    'to `before`.\n'
    '- `requires`: ids of cards ALREADY in the module (listed below) that '
    'teach what this card needs; use them instead of a new card.\n'
    '- `note`: one line for the learner: what you changed, and what a flag '
    'asks for that one card cannot give.\n'
    '- `module`: title "" unless a flag asks for more than a few cards can '
    'teach, e.g. a topic to learn first. Then a NEW module goes in right '
    "before this card's module and is taught first: its title, and a summary "
    'of what its cards must teach (the card writer reads it). Never one the '
    "subject's modules (listed below) already cover.\n"
    '- `subject`: both "" unless a flag asks to learn a whole field first, '
    'one that is a subject of its own (e.g. Lean 4 before Lean proofs). '
    '`id`: an existing subject (listed below) that teaches it, or '
    "`subject/module` for just the module of it this card's module needs; "
    "else `goal`: the new subject's goal, in the learner's words. This "
    "card's module then waits until the learner has learnt it.\n"
    'Still fix the card as far as one card can.\n'
    '\n'
    r'Math in front and back is LaTeX: `$...$` inline. Explain every symbol '
    'and name on the card, or teach it in a card before it.';

/// How a fix ended.
class FixOutcome {
  /// Of the flags of [flagged].
  new(this.flagged);

  /// The flags that it read.
  final Flagged flagged;

  /// Whether the card was changed.
  bool isDone = false;

  /// One line for him.
  String note = '';

  /// What was added beside the cards.
  Added added = (need: '', title: '', module: '');

  /// The ids of the new cards.
  List<String> cards = const [];

  /// The `rev` of the card now.
  int rev = 0;

  /// The calls of the model.
  int tries = 0;

  /// The last refusal when it is not done.
  String why = '';

  /// A row of the file of the fixes.
  Json toJson() => {
    'subject': flagged.subject,
    'card': flagged.card,
    'eids': flagged.ids,
    'ok': isDone,
    'note': note,
    'bigger': added.title,
    'module': added.module,
    'needs': added.need,
    'added': cards,
    'rev': rev,
    'tries': tries,
    'why': why,
  };
}

List<Json> _newCards(Json reply) => switch (reply['before']) {
  final List<Object?> parts => [...parts.whereType<Json>()],
  _ => const [],
};

/// Fixes flagged cards.
class FlagFixer {
  /// With the files of [editor] and the proofs of [lean]; [wait] ends when no
  /// answer to the learner is being written.
  new(this.editor, this.lean, {required this.wait})
    : flags = FlagScan(editor.all),
      _asks = FlagAsks(editor.all);

  /// Writes the cards.
  final CardEditor editor;

  /// Checks the proofs.
  final LeanCheck lean;

  /// Runs before each call of the model.
  final Future<void> Function() wait;

  /// The flags.
  final FlagScan flags;

  final FlagAsks _asks;

  CardRecord _card(Flagged flagged) =>
      editor.all.subjects.cards(flagged.subject)[flagged.card]!;

  (String prompt, Json profile) _prompt(Flagged flagged, List<String> past) {
    final store = editor.all.subjects;
    final Flagged(:subject, module: topic, card: id) = flagged;
    final cards = store.cards(subject);
    final card = cards[id]!;
    Json brief(CardRecord one) => {
      'front': one.front,
      'back': one.back,
      'requires': one.requires,
    };
    final others =
        [
          for (final (at, one) in cards.entries.indexed)
            if (one.value.module == topic &&
                !one.value.isSuspended &&
                one.key != id)
              (at, one.key, one.value),
        ]..sort((a, b) {
          final byOrder = a.$3.order.compareTo(b.$3.order);
          return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
        });
    final shown = pythonJsonEncode(
      {
        'id': id,
        ...brief(card),
        'code': card.code,
        'source': card.source,
        'excerpt': card.excerpt,
      },
      ascii: false,
      indent: 1,
    );
    final listed = pythonJsonEncode({
      for (final (_, key, one) in others) key: brief(one),
    }, ascii: false);
    final reasons = [for (final one in flagged.reasons) '- $one'].join('\n');
    final profile = profileOfModule(store.profile(subject), topic);
    final text = [
      'Subject: $subject; module: $topic',
      'The flagged card:\n$shown',
      "The learner's flag reasons:\n$reasons",
      "The module's other live cards:\n$listed",
      ..._asks.parts(flagged),
      ...past,
    ].join('\n\n');
    return (withStyle(text, cardStyle(profile)), profile);
  }

  Future<String> _leanRefusal(Json reply, CardRecord card) async {
    final code = saidIn(reply, 'code');
    final broken = await lean.check({
      'the card': code.isEmpty ? card.code : code,
      for (final (at, part) in _newCards(reply).indexed)
        'new card ${at + 1}': saidIn(part, 'code'),
    });
    return [for (final one in broken.entries) '${one.key}: ${one.value}']
        .join('; ');
  }

  Future<FixOutcome> _apply(Flagged flagged, Json reply) async {
    final Flagged(:subject, card: id) = flagged;
    final done = FixOutcome(flagged)
      ..isDone = true
      ..note = saidIn(reply, 'note')
      ..added = await _asks.apply(flagged, reply);
    final before = [
      for (final part in _newCards(reply))
        CardPart(
          front: saidIn(part, 'front'),
          back: saidIn(part, 'back'),
          source: saidIn(part, 'source'),
          quote: saidIn(part, 'quote'),
          code: saidIn(part, 'code'),
        ),
    ];
    if (before.isNotEmpty) {
      final (_, ids) = await CardSplitter(editor)
          .addBefore(subject, id, before, most: _mostBefore);
      done.cards = ids;
    }
    final old = _card(flagged);
    String or(String text, String usual) => text.isEmpty ? usual : text;
    final front = or(oneLine(saidIn(reply, 'front')), old.front);
    final back = or(oneLine(saidIn(reply, 'back')), old.back);
    final url = or(pythonStrip(saidIn(reply, 'source')), old.source);
    final edited = await editor.edit({
      'subject': subject,
      'card': id,
      'module': old.module,
      'front': front,
      'back': back,
      'source': url,
      'excerpt': url == old.source
          ? old.excerpt
          : await editor.quoted(url, front, back, saidIn(reply, 'quote')),
      'requires': [
        ...{
          ...old.requires,
          if (reply['requires'] case final List<Object?> ids)
            ...ids.map(pythonStrOf).where((one) => one != id),
        },
      ],
      'code': or(saidIn(reply, 'code'), old.code),
    });
    return done..rev = edited['rev']! as int;
  }

  /// One call of the model and what follows: the outcome, or why it went back.
  Future<(FixOutcome?, String why)> _try(
    Flagged flagged,
    List<String> past,
  ) async {
    final (prompt, profile) = _prompt(flagged, past);
    final reply = await editor.all.models.draft(_rules, prompt, _form);
    final said = 'Your last answer:\n${pythonJsonEncode(reply, ascii: false)}';
    if (wantsLean(profile)) {
      final why = await _leanRefusal(reply, _card(flagged));
      if (why.isNotEmpty) {
        past.add('$said\nLean refused it: $why');
        return (null, why);
      }
    }
    final now = flags.ofCard(flagged.subject, flagged.card);
    final fresh = [
      for (final (at, id) in (now?.ids ?? const <String>[]).indexed)
        if (!flagged.ids.contains(id)) (id, now!.reasons[at]),
    ];
    if (fresh.isNotEmpty) {
      for (final (id, reason) in fresh) {
        flagged.ids.add(id);
        flagged.reasons.add(reason);
      }
      past.add(
        '$said\nThe learner flagged the card again meanwhile (now in the '
        'reasons above): build on your answer.',
      );
      return (null, 'a new flag arrived');
    }
    try {
      return (await _apply(flagged, reply), '');
    } on RequestError catch (error) {
      editor.all.warn('flag fix of ${flagged.card} refused: ${error.message}');
      past.add('$said\nIt was refused: ${error.message}');
      return (null, error.message);
    }
  }

  /// Fixes the card of [flagged]. Its flags count as tried when this ends, done
  /// or not. When the model or Lean fails it throws and marks nothing, so the
  /// caller can try again.
  Future<FixOutcome> fix(Flagged flagged) async {
    final past = <String>[];
    var outcome = FixOutcome(flagged);
    for (var tries = 1; tries <= _mostTries && !outcome.isDone; tries++) {
      await wait();
      final (done, why) = await _try(flagged, past);
      if (done == null) {
        outcome.why = why;
      } else {
        outcome = done;
      }
      outcome.tries = tries;
    }
    flags.mark(flagged.ids);
    _note(outcome);
    return outcome;
  }

  void _note(FixOutcome outcome) {
    final file = File('${flags.folder.path}/flag_fixes.json');
    final rows = [
      if (readJson(file) case final List<Object?> old) ...old,
      {'at': editor.all.clock(), ...outcome.toJson()},
    ];
    writeJson(
      file,
      rows.length > _mostRows ? rows.sublist(rows.length - _mostRows) : rows,
    );
    final Flagged(:subject, :card) = outcome.flagged;
    editor.all.warn('flag fix $subject/$card: ${outcome.toJson()}');
  }
}
