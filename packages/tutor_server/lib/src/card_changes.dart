/// Applies the card edits of a turn right after it.
///
/// Each one that was done gives a line for the page with its kind; a refused
/// one changes nothing and goes to the tutor with the next message. An edit
/// that takes the live card away, puts new cards before it or asks for another
/// one makes the session leave it ([Leave]).
library;

import 'dart:io';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_edits.dart';
import 'package:tutor_server/src/card_mover.dart';
import 'package:tutor_server/src/card_splitter.dart';
import 'package:tutor_server/src/card_staging.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/turn.dart';

/// What the tutor reads of its refused edits.
const refusedEdits =
    'card_edits refused (nothing changed; tell the learner briefly and do '
    'not retry the same edit): ';

/// A line of the page about an edit.
typedef Notice = ({String text, NoticeKind kind});

/// The session leaves the live card, for [to] or else the next pick. [notice]
/// goes on the first message there. When it [isHeld] the live card now needs
/// cards that were not taught, so it is not finished.
typedef Leave = ({Notice notice, String to, bool isHeld});

/// What the edits of a turn did.
typedef Changed = ({List<Notice> notices, List<String> refusals, Leave? leave});

/// The edit `visual` with the drawing of its [turn]; another one as it is.
CardEdit withDrawingOf(TutorTurn turn, CardEdit edit) =>
    edit.op != 'visual' || edit.text == 'none'
    ? edit
    : edit.withDrawing({
        'side': edit.text.isEmpty ? 'back' : edit.text,
        'figure': turn.figure,
        'shader': turn.shader,
      });

List<CardPart> _partsOf(CardEdit edit) => [
  for (final part in edit.into)
    CardPart(
      front: part.front,
      back: part.back,
      source: part.source,
      quote: part.quote,
    ),
];

/// The edits of one turn on the live card.
class CardChanges {
  /// In [subject] while [live] is taught. [opens] throws when a card cannot be
  /// opened now.
  new(this.all, this.subject, this.live, {required this.opens});

  /// All subjects.
  final Curriculum all;

  /// The subject of the live card.
  final String subject;

  /// The card that is taught.
  final String live;

  /// Asks the pick for a card.
  final void Function(String card) opens;

  late final _editor = CardEditor(all);

  /// Applies [edits] in order.
  Future<Changed> apply(Iterable<CardEdit> edits) async {
    final notices = <Notice>[];
    final refusals = <String>[];
    Leave? leave;
    var isHeld = false;
    for (final edit in edits) {
      void refused(String why) {
        final said = edit.card.isEmpty && edit.op == 'add'
            ? edit.topic
            : edit.card;
        final target = said.isEmpty ? live : said;
        all.warn('card edit ${edit.op} $target refused: $why');
        refusals.add('${edit.op} $target: $why');
      }

      try {
        final (notice, left) = await _one(edit);
        notices.add(notice);
        if (left == null) continue;
        leave = left;
        // One that asks for another card keeps the hold of an earlier one.
        isHeld = isHeld || left.isHeld;
      } on RequestError catch (error) {
        refused(error.message);
      } on FormatException catch (error) {
        refused('$error');
      } on IOException catch (error) {
        refused('$error');
      }
    }
    return (
      notices: notices,
      refusals: refusals,
      leave: leave == null
          ? null
          : (notice: leave.notice, to: leave.to, isHeld: isHeld),
    );
  }

  Future<(Notice, Leave?)> _one(CardEdit edit) async {
    if (all.subjects.meta(subject) == null) {
      throw refusal(
        '$subject still runs on the repo deck, which only kuhy edits by hand',
      );
    }
    final id = edit.card.isEmpty ? live : edit.card;
    final isLive = id == live;
    (Notice, Leave?) gone(Notice notice) =>
        (notice, isLive ? (notice: notice, to: '', isHeld: false) : null);
    (Notice, Leave?) held(Notice notice, String? to) => (
      notice,
      to != null && isLive ? (notice: notice, to: to, isHeld: true) : null,
    );
    switch (edit.op) {
      case 'remove':
        final card = _editor.removeAll(subject, [id]).single;
        return gone((
          text: 'Card removed: ${card.front}',
          kind: NoticeKind.removed,
        ));
      case 'add':
        return (await _add(edit), null);
      case 'mnemonic':
        final card = await _editor.setMnemonic(subject, id, edit.text);
        return (
          card.mnemonic.isEmpty
              ? (
                  text: 'Mnemonic cleared: ${card.front}',
                  kind: NoticeKind.mnemonicCleared,
                )
              : (
                  text: 'Mnemonic set: ${card.front}',
                  kind: NoticeKind.mnemonicSet,
                ),
          null,
        );
      case 'visual':
        return (_draw(id, edit), null);
      case 'split':
        final (card, ids) = await CardSplitter(_editor)
            .split(subject, id, _partsOf(edit));
        return gone((
          text: 'Card split into ${ids.length}: ${card.front}',
          kind: .split,
        ));
      case 'prereq':
        final (card, ids) = await CardSplitter(_editor)
            .addBefore(subject, id, _partsOf(edit));
        return held((
          text: 'Prerequisites first (${ids.length}): ${card.front}',
          kind: .prereq,
        ), ids.first);
      case 'requires':
        final (card, gained) = CardMover(_editor)
            .setRequires(subject, id, edit.ids);
        final taught = all.fold().taughtIds(subject);
        return held((
          text: 'Prerequisites set: ${card.front}',
          kind: .requires,
        ), gained.where((one) => !taught.contains(one)).firstOrNull);
      case 'move':
        final card = CardMover(
          _editor,
        ).move(subject, id, edit.topic, before: edit.before, after: edit.after);
        return (
          (text: 'Card moved: ${card.front}', kind: NoticeKind.moved),
          null,
        );
      case 'next':
        return _next(edit.card);
    }
    final card = await _editor.rewrite(
      subject,
      id,
      front: edit.front,
      back: edit.back,
      source: edit.source,
      quote: edit.quote,
    );
    return (
      (text: 'Card updated: ${card.front}', kind: NoticeKind.updated),
      null,
    );
  }

  Future<Notice> _add(CardEdit edit) async {
    final module = all.subjects.cards(subject)[live]?.module ?? '';
    final (_, card) = await _editor.add(
      subject,
      CardDraft(
        topic: edit.topic.isEmpty ? module : edit.topic,
        front: edit.front,
        back: edit.back,
        source: edit.source,
        quote: edit.quote,
      ),
    );
    return (text: 'Card added: ${card.front}', kind: NoticeKind.added);
  }

  Notice _draw(String id, CardEdit edit) {
    final card = _editor.draw(subject, {id: edit.drawing})[id]!;
    return card.visual.isEmpty
        ? (
            text: 'Drawing cleared: ${card.front}',
            kind: NoticeKind.visualCleared,
          )
        : (text: 'Drawing set: ${card.front}', kind: NoticeKind.visualSet);
  }

  (Notice, Leave?) _next(String card) {
    if (card.isEmpty || card == live) {
      throw refusal('next needs a card other than the one being taught');
    }
    opens(card);
    final old = all.subjects.cards(subject)[live];
    if (old == null) throw refusal('$live is not a card of $subject');
    final notice = (
      text: 'Left for later: ${old.front}',
      kind: NoticeKind.next,
    );
    return (notice, (notice: notice, to: card, isHeld: false));
  }
}
