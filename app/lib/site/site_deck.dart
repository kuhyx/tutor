/// A deck file (the visitor's, or the sample) turned into a subject node.
library;

import 'dart:convert';

import 'package:tutor/model/card_visual.dart';
import 'package:tutor/model/json.dart';

/// A deck: a subject id and its node under `subjects/`.
typedef SiteDeck = ({String id, Json node});

/// Parses a deck file: either a list of cards (the repo's
/// `subjects/*/deck/*.json` format) or `{"title", "cards": [...]}`. A card
/// needs `id`, `front`, `back`, `source` (https) and `excerpt`; `module`
/// groups cards. Throws [FormatException] naming the first bad card.
SiteDeck parseDeck(String text, {required String name, required int now}) {
  final Object? raw = jsonDecode(text);
  final Object? cards = raw is Map<String, dynamic> ? raw['cards'] : raw;
  if (cards is! List || cards.isEmpty) {
    throw const FormatException(
      'no cards. Expected {"title", "cards": [{"id", "front", "back", '
      '"source", "excerpt"}]}',
    );
  }
  final title = raw is Map<String, dynamic> && raw['title'] is String
      ? raw['title'] as String
      : name.replaceFirst(RegExp(r'\.json$', caseSensitive: false), '');
  final id = slugOf(title);
  final out = <String, Object?>{};
  final modules = <String, String>{};
  final counts = <String, int>{};
  for (final (n, c) in cards.indexed) {
    if (c is! Map<String, dynamic>) {
      throw FormatException('card ${n + 1} is not an object');
    }
    String field(String key) {
      final v = c[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
      throw FormatException('card ${n + 1}: missing "$key"');
    }

    final source = field('source');
    if (!source.startsWith('https://')) {
      throw FormatException('card ${n + 1}: "source" must be https');
    }
    final cid = slugOf(field('id'));
    if (out.containsKey(cid)) {
      throw FormatException('card ${n + 1}: duplicate id "$cid"');
    }
    final heading = c['module'] is String ? c['module'] as String : title;
    final module = slugOf(heading);
    modules.putIfAbsent(module, () => heading);
    final order = counts[module] = (counts[module] ?? 0) + 1;
    out[cid] = {
      'module': module,
      'order': order,
      'front': field('front'),
      'back': field('back'),
      'source': source,
      'excerpt': field('excerpt'),
      'mnemonic': ?(c['mnemonic'] is String ? c['mnemonic'] : null),
      'code': ?(c['code'] is String ? c['code'] : null),
      'visual': ?CardVisual.parse(c['visual'])?.toJson(),
      'rev': 1,
      'origin': 'seed',
    };
  }
  return (
    id: id,
    node: {
      'meta': {
        'title': title,
        'goal': title,
        'status': 'active',
        'created': now,
        'plan_rev': 1,
        'rev': 1,
        'origin': 'seed',
      },
      'plan': {
        'rev': 1,
        'status': 'approved',
        'modules': [
          for (final m in modules.entries)
            {
              'id': m.key,
              'title': m.value,
              'summary': '',
              'requires': <String>[],
              'depth': 1,
              'status': 'ready',
              'recall': 0,
              'cards': counts[m.key],
            },
        ],
      },
      'cards': out,
    },
  );
}

/// A database-safe id made from [text].
String slugOf(String text) {
  var s = text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (s.isEmpty) {
    s = 'd${text.runes.fold(0, (h, r) => (h * 31 + r) & 0xffffff)}';
  }
  return s.length > 40 ? s.substring(0, 40) : s;
}
