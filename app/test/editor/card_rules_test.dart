import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/editor/card_rules.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/relay/error_text.dart';

void main() {
  test('word counts and problems', () {
    expect(wordCount('  a  b\nc '), 3);
    expect(wordCount(''), 0);
    expect(
      cardProblems(
        front: 'What is a rung?',
        back: 'One line of ladder logic.',
        source: 'https://example.org/x',
        excerpt: 'one two three four five six',
      ),
      isEmpty,
    );
    final bad = cardProblems(
      front: '',
      back: 'w ' * 31,
      source: 'http://example.org',
      excerpt: 'too short',
    );
    expect(bad, hasLength(4));
    expect(
      cardProblems(front: 'a', back: 'b', source: '::', excerpt: 'w ' * 41),
      hasLength(2),
    );
  });

  test('the phone page agrees with contract/card_fit.json', () {
    // `flutter test` runs from app/; the contract dir is the repo root's.
    final here = Directory.current.path;
    final root = here.endsWith('/app') ? Directory.current.parent.path : here;
    final raw = File('$root/contract/card_fit.json').readAsStringSync();
    final doc = jsonDecode(raw) as Map<String, dynamic>;
    expect(doc['budget'], kPageBudget);
    expect((kContentWidth, kContentHeight, kPageBudget), (320, 496, 421));
    final rows = (doc['cards'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(rows, isNotEmpty);
    for (final row in rows) {
      final card = (row['card'] as Map<String, dynamic>).cast<String, String>();
      final got = measureCard(
        front: card['front'] ?? '',
        back: card['back'] ?? '',
        code: card['code'] ?? '',
        mnemonic: card['mnemonic'] ?? '',
        excerpt: card['excerpt'] ?? '',
        source: card['source'] ?? '',
      );
      final name = row['name'];
      expect(got.height, row['height'], reason: '$name: height');
      expect(got.fits, row['fits'], reason: '$name: fits');
      expect(got.error, row['error'], reason: '$name: error');
    }
  });

  test('a card too tall for a phone is refused before Save', () {
    final ok = cardProblems(
      front: 'Which loop finds the next greater element?',
      back: 'A stack of indices.',
      source: 'https://example.org/x',
      excerpt: 'one two three four five six',
      code: List.filled(10, 'y' * 40).join('\n'),
    );
    expect(ok, isEmpty);
    List<String> withCode(String code) => cardProblems(
      front: 'Q?',
      back: 'A.',
      source: 'https://example.org/x',
      excerpt: 'one two three four five six',
      code: code,
    );
    expect(withCode(List.filled(11, 'y').join('\n')), [
      'too tall for a phone: code',
    ]);
    expect(withCode('y' * 41), ['too tall for a phone: code']);
    final longBack = cardProblems(
      front: 'Q?',
      back: List.filled(30, 'abcdefghijkl').join(' '),
      source: 'https://example.org/x',
      excerpt: 'one two three four five six',
      mnemonic: List.filled(40, 'mnemonic').join(' '),
    );
    expect(longBack, ['too tall for a phone: back']);
    expect(wrappedLines('', 10), 1);
    expect(wrappedLines('a\n\nb', 10), 3);
    expect(codeLines('  \n '), isEmpty);
  });

  test('host of a link', () {
    expect(hostOf('https://en.wikipedia.org/wiki/X'), 'en.wikipedia.org');
    expect(hostOf('nonsense'), 'nonsense');
  });

  test('phase text for every phase', () {
    expect(Phase.values.map(phaseText).toSet(), hasLength(Phase.values.length));
  });
}
