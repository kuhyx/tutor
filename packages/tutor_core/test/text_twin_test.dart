@TestOn('linux')
library;

import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart';

import 'twin.dart';

const _bits = [
  'In your own words', 'in  your own-words,', 'using their own words', //
  ', with your own words, say', 'within your own words', 'IN YOUR OWN WORDS a',
  r'\n', r'`printf("\n")`', '```\nx = `a`\n```', '```', '`', ' ', '\n', '?', //
  r'$x$', r'$$\frac{a}{b}$$', r'\$5', r'$5 or $10', r'$ a$', r'$a $', r'$', //
  'Pojęcia', 'pętla', 'o\u0301sma', 'ß', 'word', 'a-b', '12', '--', 'żółć', //
  '\u00a0',
  'İ',
  'Straße',
  'okkk',
  'hmmm',
  'Hint',
  'YES',
  'i don’t know',
  '_',
  'extraordinarily-long-word-that-never-ends-at-all',
  '😀', //
];

void main() {
  test('each letter changes its case as in Python', () async {
    final chance = Random(3);
    const bits = ['Σ', 'Σ', 'ς', 'A', 'b', ' ', '.', "'", '\u0301', 'ʰ', 'İ'];
    final texts = [
      for (var at = 0; at < 3000; at++)
        [
          for (var left = chance.nextInt(7); left >= 0; left--)
            bits[chance.nextInt(bits.length)],
        ].join(),
    ];
    final theirs =
        (await askPython('casefold_twin.py', texts))! as Map<String, Object?>;
    List<Object?> changed(String Function(String) change) => [
      for (var rune = 0; rune < 0x110000; rune++)
        if (rune < 0xd800 || rune > 0xdfff)
          if (change(String.fromCharCode(rune)) case final other
              when other != String.fromCharCode(rune))
            [rune, other],
    ];
    expect(changed(casefold), theirs['fold']);
    expect(changed(pythonLower), theirs['lower']);
    expect(texts.map(pythonLower).toList(), theirs['texts']);
  });

  test('texts, ids and card sizes are as in Python', () async {
    final chance = Random(5);
    String text(int most) => [
      for (var at = chance.nextInt(most); at >= 0; at--)
        '${_bits[chance.nextInt(_bits.length)]}${chance.nextBool() ? ' ' : ''}',
    ].join();
    final texts = ['', ..._bits, for (var at = 0; at < 3000; at++) text(7)];
    final cards = [
      for (var at = 0; at < 2000; at++)
        {
          'front': text(9),
          'back': text(14),
          'source': 'https://example.org/a',
          'excerpt': text(12),
          'mnemonic': chance.nextBool() ? '' : text(6),
          'code': chance.nextBool() ? '' : text(8),
        },
    ];
    final python =
        (await askPython('text_twin.py', {'texts': texts, 'cards': cards}))!
            as Map<String, Object?>;
    expect(python['here'], isNot(contains('/src/tutor/')));
    final theirs = python['texts']! as List<Object?>;
    for (final (at, one) in texts.indexed) {
      expect(
        {
          'pieces': [
            for (final (:text, :isCode) in codePieces(one)) [text, isCode],
          ],
          'newlines': unescapeNewlines(one),
          'scrubbed': scrubWording(one),
          'math': [
            for (final part in mathParts(one))
              [part.text, part.tex, part.display],
          ],
          'valid': isSlug(one),
          'slug': slugOf(one),
          'again': slugOf(one, taken: [slugOf(one)], fallback: 'x'),
          'words': tokenize(one),
          'folded': casefold(one),
          'reply': normaliseReply(one),
          'filler': isFiller(one, checkOpen: true),
        },
        theirs[at],
        reason: 'text $at: "$one"',
      );
    }
    final sizes = python['cards']! as List<Object?>;
    for (final (at, card) in cards.indexed) {
      final ours = measureCard(
        front: card['front']!,
        back: card['back']!,
        source: card['source']!,
        excerpt: card['excerpt']!,
        mnemonic: card['mnemonic']!,
        code: card['code']!,
      ).error;
      expect(ours, sizes[at], reason: 'card $at: $card');
    }
  });
}
