/// Loads and checks the topic files of a deck.
///
/// One JSON file for each topic, in the order of `manifest.json`; a topic too
/// big for one file goes on in `<stem>.2.json`, `<stem>.3.json` and so on.
/// Each card names the page it was written from and quotes it word for word.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/parsed_file.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/web_address.dart';

/// The file with the topics of a deck.
const manifestName = 'manifest.json';

// In the order of Python's sorted(), which the message shows.
const _keys = ['back', 'excerpt', 'front', 'id', 'source'];
const _extra = ['requires', 'mnemonic', 'code', 'visual'];

/// A topic file: its title in Anki, and the prefixes of its card ids.
class Topic {
  /// The topic in `[stem].json`.
  const new(this.stem, this.title, this.prefixes);

  /// The file name without its ending.
  final String stem;

  /// The title of its deck.
  final String title;

  /// What each card id starts with.
  final List<String> prefixes;
}

/// A topic file breaks the card format.
class CardError implements Exception {
  /// With what is wrong.
  const new(this.message);

  /// What is wrong, in words for the model or the log.
  final String message;

  @override
  String toString() => message;
}

/// One note: a question, its answer, and the evidence for it.
class DeckCard {
  /// A card of [topic].
  const new({
    required this.id,
    required this.front,
    required this.back,
    required this.source,
    required this.excerpt,
    required this.topic,
    this.requires = const [],
    this.mnemonic = '',
    this.code = '',
    this.visual,
  });

  /// The name that transcripts and the done cards know it by.
  final String id;

  /// The question.
  final String front;

  /// The answer.
  final String back;

  /// The page it was written from.
  final String source;

  /// Text of that page, word for word.
  final String excerpt;

  /// Where it belongs.
  final Topic topic;

  /// The ids of the cards that must be done before this one opens.
  final List<String> requires;

  /// A memory aid, never checked against the source.
  final String mnemonic;

  /// A code skeleton with its layout, never checked against the source.
  final String code;

  /// A drawing of the app's own, checked when it was written.
  final Json? visual;

  /// The host of the source without `www.`: the source tag of the card.
  String get sourceHost {
    final host = WebAddress.of(source).host ?? '';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  /// `too tall for a phone: <field>` when the card is taller than one page.
  String? get fitProblem => measureCard(
    front: front,
    back: back,
    excerpt: excerpt,
    source: source,
    mnemonic: mnemonic,
    code: code,
  ).error;
}

/// One card from its JSON object, or a [CardError] that says what is wrong.
///
/// Without [fit] a card may be too tall for a phone: one that was stored
/// before that rule.
DeckCard cardOf(Object? raw, Topic topic, String where, {bool fit = true}) {
  if (raw is! Json ||
      !_keys.every(raw.containsKey) ||
      !raw.keys.every((key) => _keys.contains(key) || _extra.contains(key))) {
    throw CardError(
      '$where: a card must be an object with exactly ${pythonStrOf(_keys)} '
      "and optionally 'requires', 'mnemonic', 'code', 'visual'",
    );
  }
  final said = {
    for (final key in _keys)
      if (raw[key] case final String text) key: pythonStrip(text),
  };
  if (said.length < _keys.length || said.containsValue('')) {
    throw CardError('$where: every field must be a non-empty string');
  }
  final card = DeckCard(
    id: said['id']!,
    front: said['front']!,
    back: said['back']!,
    source: said['source']!,
    excerpt: said['excerpt']!,
    topic: topic,
    requires: _requires(raw, where),
    mnemonic: _mnemonic(raw, where),
    code: _optional(raw, 'code', where).replaceFirst(_blankEnd, ''),
    visual: switch (raw['visual']) {
      null => null,
      final Json drawing => drawing,
      _ => throw CardError('$where: visual must be an object'),
    },
  );
  final address = WebAddress.of(card.source);
  final problems = [
    if (card.requires.contains(card.id)) 'a card cannot require itself',
    if (!topic.prefixes.any(card.id.startsWith))
      'id must start with one of ${_tuple(topic.prefixes)}',
    if (address.scheme != 'https' || address.host == null)
      'source must be an https URL',
    if (splitWords(card.front).length > kFrontWords)
      'front is over $kFrontWords words',
    if (splitWords(card.back).length > kBackWords)
      'back is over $kBackWords words',
    if (splitWords(card.excerpt).length case final count
        when count < kExcerptWords.$1 || count > kExcerptWords.$2)
      'excerpt must be ${kExcerptWords.$1}-${kExcerptWords.$2} words',
    if (fit) ?card.fitProblem,
  ];
  if (problems.isEmpty) return card;
  throw CardError('$where (${card.id}): ${problems.join('; ')}');
}

final _blankEnd = RegExp('[$pythonSpaceClass]+\$');

/// `repr(tuple)`, which has a comma after a lone item.
String _tuple(List<String> items) =>
    '(${items.map(pythonReprOf).join(', ')}${items.length == 1 ? ',' : ''})';

String _optional(Json raw, String name, String where) {
  if (!raw.containsKey(name)) return '';
  final value = raw[name];
  if (value is String && pythonStrip(value).isNotEmpty) return value;
  throw CardError('$where: $name must be a non-empty string');
}

String _mnemonic(Json raw, String where) {
  final text = pythonStrip(_optional(raw, 'mnemonic', where));
  if (text.contains('\n') || text.contains('\r')) {
    throw CardError('$where: mnemonic must be one line');
  }
  if (splitWords(text).length > kMnemonicWords) {
    throw CardError('$where: mnemonic is over $kMnemonicWords words');
  }
  return text;
}

List<String> _requires(Json raw, String where) {
  if (!raw.containsKey('requires')) return const [];
  final items = raw['requires'];
  if (items is List<Object?>) {
    final ids = [
      for (final item in items)
        if (item is String && pythonStrip(item).isNotEmpty) pythonStrip(item),
    ];
    if (ids.toSet().length == items.length) return ids;
  }
  throw CardError('$where: requires must be a list of distinct card ids');
}

/// Throws a [CardError] unless each required id is one of [cards] and no chain
/// of them comes back to its start.
void checkRequires(List<DeckCard> cards) {
  final byId = {for (final card in cards) card.id: card};
  for (final card in cards) {
    final unknown = [
      for (final id in card.requires)
        if (!byId.containsKey(id)) id,
    ];
    if (unknown.isNotEmpty) {
      throw CardError(
        '${card.id} requires unknown card(s) ${pythonStrOf(unknown)}',
      );
    }
  }
  final finished = <String>{};
  void visit(DeckCard card, List<String> path) {
    if (path.contains(card.id)) {
      throw CardError('requires cycle: ${[...path, card.id].join(' -> ')}');
    }
    if (finished.contains(card.id)) return;
    for (final need in card.requires) {
      visit(byId[need]!, [...path, card.id]);
    }
    finished.add(card.id);
  }

  for (final card in cards) {
    visit(card, []);
  }
}

/// The topics of the deck in [folder], in the order they are taught.
List<Topic> topicsOf(Directory folder) {
  final file = File('${folder.path}/$manifestName');
  final read = pythonJsonDecodeBytes(file.readAsBytesSync());
  return [
    for (final one in read! as List<Object?>)
      if (one case {
        'stem': final String stem,
        'title': final String title,
        'prefixes': final List<Object?> prefixes,
      })
        Topic(stem, title, prefixes.cast<String>())
      else
        throw CardError('${file.path}: not a topic: ${pythonStrOf(one)}'),
  ];
}

/// The cards of each topic file, by all that they depend on beside its bytes.
/// Each request loads the deck, and to measure its cards again takes far longer
/// than to read them.
final _topics = <(String, String, String), ParsedFiles<List<DeckCard>>>{};

/// Each card of one topic file. Nobody may change the list.
List<DeckCard> loadTopic(File file, Topic topic) {
  final name = file.uri.pathSegments.last;
  final known = _topics[(name, topic.title, topic.prefixes.join('\n'))] ??=
      ParsedFiles((bytes) => _cardsOf(bytes, topic, name));
  return known.read(file);
}

List<DeckCard> _cardsOf(Uint8List bytes, Topic topic, String name) {
  final read = pythonJsonDecodeBytes(bytes);
  if (read is! List<Object?>) {
    throw CardError('$name: the file must hold a JSON array of cards');
  }
  return [
    for (final (at, item) in read.indexed) cardOf(item, topic, '$name[$at]'),
  ];
}

/// Each card of the deck in [folder]; no id comes twice.
///
/// A folder without a manifest (a part of a deck) has the topics [otherwise].
List<DeckCard> loadDeck(Directory folder, {List<Topic> otherwise = const []}) {
  final cards = <DeckCard>[];
  final own = File('${folder.path}/$manifestName').existsSync();
  for (final topic in own ? topicsOf(folder) : otherwise) {
    final first = File('${folder.path}/${topic.stem}.json');
    if (!first.existsSync()) {
      throw CardError('missing topic file ${first.path}');
    }
    cards.addAll(loadTopic(first, topic));
    for (var part = 2; ; part++) {
      final more = File('${folder.path}/${topic.stem}.$part.json');
      if (!more.existsSync()) break;
      cards.addAll(loadTopic(more, topic));
    }
  }
  final seen = <String>{};
  for (final card in cards) {
    if (!seen.add(card.id)) throw CardError('duplicate card id ${card.id}');
  }
  checkRequires(cards);
  return cards;
}
