/// Puts a post-mortem into the cards of the unit: new ones, changed ones and
/// ones that go.
///
/// In this order, as new cards count toward the fewest that a module keeps.
/// What is refused is written down and never thrown: one bad card must not lose
/// the others.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/coverage.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';

final RegExp _sentenceEnd = pythonRegExp(r'[.!?](?=\s)');

/// Gives the card its own page, which holds one sentence made of the card, so
/// that its source always supports it; the address.
String seedCard(
  Sources sources,
  String unit,
  int revision,
  String front,
  String back,
) {
  final tag = '${sha256.convert(utf8.encode('$front\n$back'))}'.substring(0, 8);
  final url = 'https://$postmortemHost/$unit/$revision/$tag';
  sources.seedText(
    url,
    'Post-mortem of $unit: $front $back'.replaceAll(_sentenceEnd, ';'),
  );
  return url;
}

/// Changes the cards.
class Applier {
  /// With [editor]; what is done in the old deck is marked in [store].
  const new(this.editor, this.store);

  /// Writes the cards.
  final CardEditor editor;

  /// The progress of the learner.
  final Store store;

  /// Adds a card to [module] on a page of its own; its id. A [RequestError]
  /// when it is refused. [origin] and [unit] say where it comes from.
  Future<String> addSeeded(
    String subject,
    String module, {
    required String origin,
    required String unit,
    required int revision,
    required String front,
    required String back,
  }) async {
    final (id, _) = await editor.add(
      subject,
      CardDraft(
        topic: module,
        front: front,
        back: back,
        source: seedCard(editor.all.sources, unit, revision, front, back),
        quote: '$front $back',
        isBuilt: true,
        origin: '$origin:$unit:$revision',
      ),
    );
    return id;
  }

  /// Applies [analysis] as [revision]: what was `added`, `edited`, `untaught`,
  /// `suspended` and `refused`.
  Future<Json> apply(Json analysis, int revision) async {
    final run = _Run(this, analysis, revision);
    await run.add();
    await run.edit();
    run.suspend();
    return run.done;
  }
}

class _Run {
  new(this.by, this.analysis, this.revision);

  final Applier by;
  final Json analysis;
  final int revision;

  final List<String> _added = [];
  final List<String> _edited = [];
  final List<String> _untaught = [];
  final List<Json> _suspended = [];
  final List<Json> _refused = [];

  Json get done => {
    'added': _added,
    'edited': _edited,
    'untaught': _untaught,
    'suspended': _suspended,
    'refused': _refused,
  };

  String get _unit => analysis['unit']! as String;
  String get _subject => analysis['subject']! as String;

  void _refuse(String what, String card, String why) {
    by.editor.all.warn('post-mortem: $what of $card refused: $why');
    _refused.add({'op': what, 'card': card, 'reason': why});
  }

  List<Json> _rows(String name) => (analysis[name]! as List<Object?>).cast();

  Future<void> add() async {
    final module = (analysis['modules']! as List<Object?>).first! as String;
    for (final card in _rows('new_cards')) {
      final front = card['front']! as String;
      try {
        final id = await by.addSeeded(
          _subject,
          module,
          origin: 'postmortem',
          unit: _unit,
          revision: revision,
          front: front,
          back: card['back']! as String,
        );
        _added.add(id);
      } on RequestError catch (error) {
        _refuse('add', front, error.message);
      }
    }
  }

  Iterable<Json> _toChange(String change) =>
      _rows('cards').where((card) => card['change'] == change);

  Future<void> edit() async {
    final all = by.editor.all;
    for (final card in _toChange('edit')) {
      final id = card['id']! as String;
      try {
        await _rewrite(id, card);
      } on RequestError catch (error) {
        _refuse('edit', id, error.message);
        continue;
      }
      _edited.add(id);
      if (!all.fold().taughtIds(_subject).contains(id)) continue;
      // A new text alone does not make him learn the card again.
      all.log.append([all.events.untaught((_subject, id), all.clock())]);
      by.store.unfinishCard(id);
      _untaught.add(id);
    }
  }

  Future<void> _rewrite(String id, Json card) async {
    final all = by.editor.all;
    final old = all.subjects.cards(_subject)[id];
    if (old == null) throw refusal('no such card');
    String or(Object? text, String otherwise) {
      final found = oneLine(text! as String);
      return found.isEmpty ? otherwise : found;
    }

    final front = or(card['new_front'], old.front);
    final back = or(card['new_back'], old.back);
    final url = seedCard(all.sources, _unit, revision, front, back);
    final hint = '$front $back';
    await by.editor.edit({
      'subject': _subject,
      'card': id,
      'module': old.module,
      'front': front,
      'back': back,
      'source': url,
      'excerpt': await by.editor.quoted(url, front, back, hint),
      'requires': old.requires,
    }, isJudged: false);
  }

  void suspend() {
    for (final card in _toChange('suspend')) {
      final id = card['id']! as String;
      try {
        by.editor.removeAll(_subject, [id]);
      } on RequestError catch (error) {
        _refuse('suspend', id, error.message);
        continue;
      }
      _suspended.add({'id': id, 'reason': card['finding']});
    }
  }
}
