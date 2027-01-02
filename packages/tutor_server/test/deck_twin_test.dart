/// Cards, decks and drawings: the same answers and errors as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' show parseExpr;
import 'package:tutor_server/src/card_visual.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/web_address.dart';

import 'twin.dart';

const List<Object?> _odd = [
  null, 0, 1, 2.5, true, '', ' ', 'x', <Object?>[], <String, Object?>{}, //
  [1, 2], -3, 1e20, 'żółć', r'\n$', "it's",
];
const _pieces = [
  'x', 'k', '2', '0', '.5', '1.', '3e2', '+', '-', '*', '/', '^', '**', '(', //
  ')', ',', ' ', 'sin(', 'atan(', 'log(', 'log2(', 'pow(', 'min(', 'floor(', //
  'smoothstep(', 'pi', 'e', 'y', 'mod(', 'sign(', 'exp(', 'step(', 'fract(', //
  'clamp(', 'mix(', 'sqrt(', 'abs(', 'ż', '"', '\u00a0', '\t', '1)', 'x)', //
];
const _addresses = [
  'https://Example.org/a?b=c#d', 'HTTPS://www.a.pl', 'http://a.pl/', '', //
  'https:///a', 'https://u:p@Host.pl:80/x', 'https://[::1]:8/', 'a/b:c', //
  '//a.b/c', ' https://a.b/ż ó', 'https://a.b\n/c', 'mailto:a@b', '1a://b', //
  'https://a?b/c', 'https://www.www.a', 'https://:80', 'https', 'https:a',
];

Object? _plain(Object? value) => jsonDecode(jsonEncode(value));

List<Object?> _shown(DeckCard card) => [
  card.id, card.front, card.back, card.source, card.excerpt, card.requires, //
  card.mnemonic, card.code, card.visual, card.sourceHost, card.topic.title, //
  card.fitProblem,
];

Object? _orError(Object? Function() run) {
  try {
    return _plain(run());
  } on CardError catch (error) {
    return error.message;
  }
}

void main() {
  final chance = Random(11);
  T one<T>(List<T> all) => all[chance.nextInt(all.length)];
  bool comes(int percent) => chance.nextInt(100) < percent;
  String words(int most) => [
    for (var left = chance.nextInt(most); left >= 0; left--)
      one(['a', 'żółw', 'b-c', r'$x$', '😀', 'long-long-word', 'is', '\u00a0']),
  ].join(' ');

  Json card() {
    final raw = <String, Object?>{
      'id': '${comes(90) ? 'a-' : one(['b-', 'c-'])}${chance.nextInt(9)}',
      'front': words(comes(80) ? 12 : 40),
      'back': words(comes(80) ? 20 : 50),
      'source': comes(80) ? 'https://www.a.pl/x' : one(_addresses),
      'excerpt': 'one two three four five six ${words(comes(80) ? 9 : 60)}',
      if (comes(20)) 'requires': comes(70) ? ['a-1', 'a-2'] : one(_odd),
      if (comes(20)) 'mnemonic': comes(70) ? words(9) : one(_odd),
      if (comes(20)) 'code': comes(60) ? 'a {\n  b;\n}\n ' : one(_odd),
      if (comes(20)) 'visual': comes(70) ? {'side': 'back'} : one(_odd),
      if (comes(3)) 'more': 1,
    };
    if (comes(8)) raw[one(raw.keys.toList())] = one(_odd);
    if (comes(3)) raw.remove(one(raw.keys.toList()));
    return raw;
  }

  String expression() =>
      [for (var left = chance.nextInt(8); left >= 0; left--) one(_pieces)]
          .join();

  Object? place() => comes(75)
      ? chance.nextInt(20) - 8
      : comes(50)
      ? one(['a', 'a * 2', 'pi', '1/0', 'zz', 'sin(a) + 1', '2 +'])
      : one(_odd);

  Json item() {
    final kind = one([
      'plot', 'path', 'point', 'line', 'arrow', 'polygon', 'circle', 'angle', //
      'text', 'bar',
    ]);
    final many = switch (kind) {
      'point' || 'circle' || 'text' => 1,
      'line' || 'arrow' => 2,
      _ => 3,
    };
    return {
      // A list as the kind ends the Python program.
      'kind': comes(96) ? kind : one(['?', 7, null, true]),
      if (comes(95))
        'at': [
          for (
            var left = comes(90) ? many : chance.nextInt(70);
            left > 0;
            left--
          )
            if (comes(98)) [place(), place()] else one(_odd),
        ],
      if (comes(90))
        'expr': one(['x^2', 'sin(x)', 'a * x', 't', 'log(-1)', '1/x', 'x +']),
      if (comes(50)) 'expr_y': one(['t', 'cos(t)', '', 'q']),
      if (comes(20)) 'from': place(),
      if (comes(20)) 'to': place(),
      if (comes(50)) 'r': place(),
      if (comes(70)) 'label': comes(80) ? words(30) : one(_odd),
      if (comes(40)) 'color': one(['red', 'blue', 'pink', 3]),
      if (comes(30)) 'dashed': one([true, false, 1]),
      if (comes(30)) 'fill': true,
    };
  }

  Object? figure() => comes(4)
      ? one(_odd)
      : {
          'title': comes(90) ? words(6) : one(_odd),
          'x': comes(95) ? [-5, if (comes(50)) 5 else 5.0] : one(_odd),
          'y': comes(95)
              ? [0, 7.5]
              : one([
                  ...[
                    [3, 1],
                    ['a', 2],
                  ],
                  null,
                ]),
          'axes': one([true, false, 1]),
          'equal': comes(50),
          if (comes(60))
            'params': [
              for (var left = comes(90) ? 1 : 6; left > 0; left--)
                {
                  'name': comes(95) ? 'a' : one(['x', 'sin', '1a', 'ż', 4]),
                  'min': comes(97) ? 0 : one(_odd),
                  'max': comes(97) ? 2.5 : one(_odd),
                  if (comes(90)) 'value': comes(95) ? place() : one(_odd),
                  if (comes(50)) 'label': words(4),
                },
            ],
          'items': [
            for (
              var left = comes(97) ? 1 + chance.nextInt(3) : 42;
              left > 0;
              left--
            )
              item(),
          ],
        };

  Object? shader() => comes(10)
      ? one(_odd)
      : {
          'title': comes(80) ? words(5) : one(_odd),
          'source': comes(90)
              ? '${r'void main() {\n}'}${' x' * chance.nextInt(2200)}'
              : one(_odd),
        };

  test('cards, decks and drawings are as in Python', () async {
    final folder = Directory.systemTemp.createTempSync('tutor_deck');
    addTearDown(() => folder.deleteSync(recursive: true));
    final cards = [
      for (var at = 0; at < 4000; at++)
        {
          'raw': comes(99) ? card() : one(_odd),
          'one': comes(30),
          'fit': comes(80),
        },
    ];
    final decks = [
      '../../tests/fixtures/deck',
      '../../subjects/automation/deck',
      for (var at = 0; at < 200; at++) _deck(folder, at, chance),
    ];
    final figures = [
      for (var at = 0; at < 4000; at++)
        [
          figure(),
          if (comes(5))
            one(_odd)
          else
            {
              'side': one(['front', 'back', 'back', 'left']),
              if (comes(60)) 'figure': figure(),
              if (comes(40)) 'shader': shader(),
            },
        ],
    ];
    final shaders = [for (var at = 0; at < 400; at++) shader()];
    final expressions = [
      for (final text in [
        '', '((((', 'x' * 201, 'log2(x)', 'floor(log2(x * 8))', '1.e2', //
        'atan(1 / 0)', 'pow(log(-1), 0)', 'smoothstep(1, 1, x)', //
        '${'(' * 41}x${')' * 41}', '${'(' * 39}x${')' * 39}', //
        for (var at = 0; at < 20000; at++) expression(),
      ])
        {
          'text': text,
          'at': [-2.5, 0.0, 0.75, 1024.0],
        },
    ];
    final python =
        (await askPython('deck_twin.py', {
              'cards': cards,
              'decks': decks,
              'figures': figures,
              'shaders': shaders,
              'expressions': expressions,
              'addresses': _addresses,
            }))!
            as Json;
    expect(python['here'], isNot(contains('/src/tutor/')));
    expect(pythonJsonEncode([figureSchema, shaderSchema]), python['schemas']);

    void same<T>(String name, List<T> cases, Object? Function(T) ours) {
      final theirs = python[name]! as List<Object?>;
      for (final (at, one) in cases.indexed) {
        expect(ours(one), theirs[at], reason: '$name $at: ${jsonEncode(one)}');
      }
    }

    same('cards', cards, (one) {
      final topic = Topic('t', 'T', ['a-', if (one['one'] != true) 'b-']);
      return _orError(
        () =>
            _shown(cardOf(one['raw'], topic, 'f[1]', fit: one['fit']! as bool)),
      );
    });
    same('decks', decks, (path) {
      return _orError(
        () => [for (final one in loadDeck(Directory(path))) _shown(one)],
      );
    });
    void quiet(String _) {}
    same('figures', figures, (one) {
      final (found, bad) = checkFigure(one[0], warn: quiet);
      final (visual, wrong) = checkVisual(one[1], warn: quiet);
      return [
        _plain(found),
        bad,
        _plain([visual, wrong]),
        visualSection(visual),
        pythonJsonEncode(found),
      ];
    });
    same('shaders', shaders, (one) => cleanShader(one, warn: quiet));
    same('addresses', _addresses, (text) {
      final cut = WebAddress.of(text);
      return [cut.scheme, cut.place, cut.path, cut.query, cut.host];
    });
    final theirs = python['expressions']! as List<Object?>;
    for (final (at, one) in expressions.indexed) {
      _sameExpression(one, theirs[at]);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

void _sameExpression(Json one, Object? theirs) {
  final text = one['text']! as String;
  final Object ours;
  try {
    final run = parseExpr(text, {'x', 'k'});
    ours = [
      for (final x in one['at']! as List<double>) run({'x': x, 'k': 0.5}),
    ];
  } on FormatException catch (error) {
    expect(error.message, theirs, reason: text);
    return;
  }
  expect(theirs, isA<List<Object?>>(), reason: text);
  for (final (at, value) in (ours as List<double>).indexed) {
    final other = (theirs! as List<Object?>)[at] as num?;
    expect(
      value,
      other == null ? isNaN : closeTo(other, 1e-9 * max(1, other.abs())),
      reason: '$text at $at',
    );
  }
}

/// A small deck, often with something wrong in it.
String _deck(Directory folder, int at, Random chance) {
  final deck = Directory('${folder.path}/$at')..createSync();
  void write(String name, Object? value) =>
      File('${deck.path}/$name').writeAsStringSync(jsonEncode(value));
  Json card(String id) => {
    'id': id,
    'front': 'What?',
    'back': 'That.',
    'source': 'https://a.pl/',
    'excerpt': 'one two three four five six',
    if (chance.nextBool())
      'requires': ['${chance.nextBool() ? 'a' : 'b'}-${chance.nextInt(5)}'],
  };
  write(manifestName, [
    for (final stem in ['a', 'b'])
      {
        'stem': stem,
        'title': stem.toUpperCase(),
        'prefixes': ['$stem-'],
      },
  ]);
  if (chance.nextInt(20) > 0) {
    write('a.json', [for (var n = 0; n < 3; n++) card('a-$n')]);
  }
  if (chance.nextBool()) {
    write('a.2.json', [card('a-${chance.nextInt(8)}')]);
    write('a.4.json', [card('not read')]);
  }
  write('b.json', chance.nextInt(20) == 0 ? {} : [card('b-0'), card('b-1')]);
  return deck.path;
}
