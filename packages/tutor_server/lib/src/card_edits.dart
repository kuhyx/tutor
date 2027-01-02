/// The `card_edits` of a turn: the changes that it asks for in the deck.
///
/// The ops are in DOCS-contract-deck-edits.md and DOCS-contract-struggle.md. An
/// empty `card` is the target card and an empty `topic` its topic. An entry
/// without a known op is left out, but a split keeps each slot of `into`: with
/// an empty one the whole edit is refused, and not quietly made smaller.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The ops that change the order of a deck.
const structureOps = ['prereq', 'requires', 'move', 'next'];

/// Each op.
const List<String> cardEditOps = [
  'edit', 'add', 'remove', 'mnemonic', 'visual', 'split', //
  ...structureOps, 'app',
];

/// The ops that read `into`.
const _drafts = {'split', 'prereq'};

const Json _text = {'type': 'string'};
const Json _partSchema = {
  'type': 'object',
  'properties': {
    'front': _text,
    'back': _text,
    'source': _text,
    'quote': _text,
  },
  'required': ['front', 'back', 'source', 'quote'],
  'additionalProperties': false,
};
const Json _itemSchema = {
  'type': 'object',
  'properties': {
    'op': {'type': 'string', 'enum': cardEditOps},
    'card': _text,
    'topic': _text,
    'front': _text,
    'back': _text,
    'source': _text,
    'quote': _text,
    'reason': _text,
    'text': _text,
    'before': _text,
    'after': _text,
    'into': {'type': 'array', 'items': _partSchema},
    'ids': {'type': 'array', 'items': _text},
  },
  'required': [
    'op', 'card', 'topic', 'front', 'back', 'source', 'quote', 'reason', //
    'text', 'before', 'after', 'into', 'ids',
  ],
  'additionalProperties': false,
};

/// What a reply may hold as its `card_edits`.
const Json cardEditsSchema = {
  'type': 'array',
  'description':
      'Usually []. One entry per change to the deck: op edit (card, front, '
      'back; optionally a new source URL and quote), add (topic, front, '
      'back, source URL, quote), remove (card), mnemonic (card, text: a '
      'memory aid of at most 40 words on one line, empty text clears it), '
      "visual (card, text: back, front or none: puts THIS turn's `figure` or "
      "`shader` on that side of the card, none takes the card's drawing "
      'off), split (card, into: 2-4 smaller cards, each front, back, quote '
      "and a source URL, empty = the card's own source); prereq (card, into: "
      '1-4 NEW cards the learner needs first, each like a split part; they '
      'go before the card, it requires them, and the session switches to the '
      'first), requires (card, ids: exactly the card ids it needs first, [] '
      'clears), move (card, topic, before or after: a card id of that topic, '
      'both empty = last), next (card: teach it now); app (text: a change to '
      'how the app itself works, which the learner asked for; rule 15); '
      "`quote`: words of the page's supporting sentence, in the page's "
      'language (searched for, never copied); empty card = the target card, '
      'empty topic = its topic, an empty field keeps the old text; `text`, '
      '`into`, `ids`, `before` and `after` are empty when the op does not '
      'use them. `reason`: why, in a few words.',
  'items': _itemSchema,
};

/// One card that a split makes; an empty text is "not given".
class SplitPart {
  /// With the texts that are given.
  const new({
    this.front = '',
    this.back = '',
    this.source = '',
    this.quote = '',
  });

  /// The part that the model wrote as [raw]; an empty one for junk.
  factory read(Object? raw) => raw is! Json
      ? const SplitPart()
      : SplitPart(
          front: _words(raw, 'front'),
          back: _words(raw, 'back'),
          source: _words(raw, 'source'),
          quote: _words(raw, 'quote'),
        );

  /// The question.
  final String front;

  /// The answer.
  final String back;

  /// The address of the page behind it.
  final String source;

  /// Words of that page.
  final String quote;

  /// As JSON.
  Json get fields => {
    'front': front,
    'back': back,
    'source': source,
    'quote': quote,
  };
}

/// One change; an empty text is "not given".
class CardEdit {
  /// The change [op], one of [cardEditOps].
  const new(
    this.op, {
    this.card = '',
    this.topic = '',
    this.front = '',
    this.back = '',
    this.source = '',
    this.quote = '',
    this.reason = '',
    this.text = '',
    this.before = '',
    this.after = '',
    this.into = const [],
    this.ids = const [],
    this.drawing = const {},
  });

  /// What to do.
  final String op;

  /// The card that is changed.
  final String card;

  /// Where a new or moved card goes.
  final String topic;

  /// The new question.
  final String front;

  /// The new answer.
  final String back;

  /// The address of the page behind it.
  final String source;

  /// Words of that page.
  final String quote;

  /// Why, in a few words.
  final String reason;

  /// The memory aid, the side of a drawing or the change to the app.
  final String text;

  /// The card that comes after a moved one.
  final String before;

  /// The card that comes before a moved one.
  final String after;

  /// The new cards of a split or a `prereq`.
  final List<SplitPart> into;

  /// The cards that [card] needs.
  final List<String> ids;

  /// The drawing of this turn, for the op `visual`.
  final Json drawing;

  /// The same with the drawing [made].
  CardEdit withDrawing(Json made) => CardEdit(
    op,
    card: card,
    topic: topic,
    front: front,
    back: back,
    source: source,
    quote: quote,
    reason: reason,
    text: text,
    before: before,
    after: after,
    into: into,
    ids: ids,
    drawing: made,
  );

  /// As JSON.
  Json get fields => {
    'op': op,
    'card': card,
    'topic': topic,
    'front': front,
    'back': back,
    'source': source,
    'quote': quote,
    'reason': reason,
    'text': text,
    'before': before,
    'after': after,
    'into': [for (final part in into) part.fields],
    'ids': ids,
    'drawing': drawing,
  };
}

String _words(Json raw, String key) => splitWords(textOr(raw[key])).join(' ');

CardEdit? _one(Object? raw) {
  if (raw is! Json) return null;
  final op = raw['op'];
  if (op is! String || !cardEditOps.contains(op)) return null;
  return CardEdit(
    op,
    card: _words(raw, 'card'),
    topic: _words(raw, 'topic'),
    front: _words(raw, 'front'),
    back: _words(raw, 'back'),
    source: _words(raw, 'source'),
    quote: _words(raw, 'quote'),
    reason: _words(raw, 'reason'),
    text: _words(raw, 'text'),
    before: _words(raw, 'before'),
    after: _words(raw, 'after'),
    into: switch (raw['into']) {
      final List<Object?> parts when _drafts.contains(op) => [
        ...parts.map(SplitPart.read),
      ],
      _ => const [],
    },
    ids: switch (raw['ids']) {
      final List<Object?> ids => [
        for (final id in ids)
          if (splitWords(pythonStrOf(id)).join(' ') case final found
              when found.isNotEmpty)
            found,
      ],
      _ => const [],
    },
  );
}

/// The well-formed entries of the `card_edits` of a turn.
List<CardEdit> parseCardEdits(Object? raw) => [
  for (final item in raw is List<Object?> ? raw : const <Object?>[])
    ?_one(item),
];
