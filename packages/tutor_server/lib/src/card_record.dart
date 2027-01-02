/// A card of a subject, as in `cards.json`.
library;

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

T _read<T>(Json raw, String key, [T? otherwise]) =>
    switch (raw.containsKey(key) ? raw[key] : otherwise) {
      final T value => value,
      _ => throw bad('a stored card has a bad $key'),
    };

/// A card; its id is the key in the file.
class CardRecord {
  /// A new one.
  new({
    required this.module,
    required this.order,
    required this.front,
    required this.back,
    required this.source,
    required this.excerpt,
    this.requires = const [],
    this.rev = 1,
    this.origin = 'generated',
    this.created = 0,
    this.isSuspended = false,
    this.tutor = const {},
    this.mnemonic = '',
    this.splitOf = '',
    this.code = '',
    this.visual = const {},
  });

  /// What the file holds. Its texts were checked when it was written.
  factory fromJson(Json raw) => CardRecord(
    module: _read(raw, 'module'),
    order: _read(raw, 'order'),
    front: _read(raw, 'front'),
    back: _read(raw, 'back'),
    source: _read(raw, 'source'),
    excerpt: _read(raw, 'excerpt'),
    requires: [
      for (final id in _read<List<Object?>>(raw, 'requires', const []))
        if (id is String) id else throw bad('a stored card has a bad requires'),
    ],
    rev: _read(raw, 'rev', 1),
    origin: _read(raw, 'origin', 'generated'),
    created: _read(raw, 'created', 0),
    isSuspended: _read(raw, 'suspended', false),
    tutor: _read(raw, 'tutor', const {}),
    mnemonic: _read(raw, 'mnemonic', ''),
    splitOf: _read(raw, 'split_of', ''),
    code: _read(raw, 'code', ''),
    visual: _read(raw, 'visual', const {}),
  );

  /// The module that teaches it.
  String module;

  /// Its place in the module.
  int order;

  /// The question.
  String front;

  /// The answer.
  String back;

  /// The page that says it.
  String source;

  /// The words of that page.
  String excerpt;

  /// The cards that come first.
  List<String> requires;

  /// Goes up with each edit.
  int rev;

  /// Who made it.
  String origin;

  /// When it was made, in ms.
  int created;

  /// It is not asked.
  bool isSuspended;

  /// Notes for the tutor.
  Json tutor;

  /// A memory aid.
  String mnemonic;

  /// The card that a split made this one from.
  String splitOf;

  /// Code to look at.
  String code;

  /// A drawing.
  Json visual;

  /// How it shows on a page of a phone, with its answer.
  CardMeasure measure() => measureCard(
    front: front,
    back: back,
    code: code,
    mnemonic: mnemonic,
    excerpt: excerpt,
    source: source,
  );

  Json get _words => {
    'module': module,
    'order': order,
    'front': front,
    'back': back,
    'source': source,
    'excerpt': excerpt,
    'requires': requires,
    'rev': rev,
    'origin': origin,
    'created': created,
    'suspended': isSuspended,
    // Older cards have none of these.
    if (tutor.isNotEmpty) 'tutor': tutor,
    if (mnemonic.isNotEmpty) 'mnemonic': mnemonic,
    if (splitOf.isNotEmpty) 'split_of': splitOf,
    if (code.isNotEmpty) 'code': code,
  };

  /// As in the file; refuses one over [maxCardBytes]. Whether it fits on a
  /// phone is not asked: every commit writes the old cards too.
  Json toJson() {
    final words = _words;
    if (jsonBytes(words) > maxCardBytes) {
      throw bad('card is over $maxCardBytes bytes');
    }
    return {...words, if (visual.isNotEmpty) 'visual': visual};
  }
}
