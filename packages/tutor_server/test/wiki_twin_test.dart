/// The search for source pages: the same questions, pages and files as in
/// Python, on a made-up web.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/wiki.dart';

import 'subjects.dart' show chance, filesOf, one, rarely;
import 'twin.dart';

const _titles = [
  'Graph theory', 'Żółw & "co"', "C++ (język)/it's", 'List of cats', //
  'Mercury (disambiguation)', 'A_b~c.d-e', 'İstanbul*!(x)', '50% of π + 1',
];

String _text() => [
  for (var left = one([10, 400, 2600]); left > 0; left--)
    one(['graph', 'żółw', '\u00a0node\n', '😀', 'edge, and', '\u2003']),
].join(' ');

String _answer() => jsonEncode(
  one<Object?>([
    if (rarely()) ...[
      const <Object?>[],
      const {'query': <String, Object?>{}},
    ],
    {
      'query': {
        'search': [
          for (var left = chance.nextInt(5); left > 0; left--)
            one<Object>([
              {'title': one(_titles)},
              {'title': one(_titles)},
              {'title': 7},
              {'pageid': 1},
              'x',
            ]),
        ],
        'pages': [
          if (!rarely())
            {
              if (!rarely()) 'title': one(_titles),
              if (!rarely()) 'extract': _text(),
              if (rarely(4)) 'pageprops': {'disambiguation': ''},
              if (rarely(4)) 'pageprops': {'other': ''},
            },
        ],
      },
    },
  ]),
);

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_wiki'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('the pages and the files are as in Python', () async {
    final answers = [for (var i = 0; i < 97; i++) _answer()];
    List<String> some(int most) => [
      for (var left = chance.nextInt(most); left > 0; left--) one(_titles),
    ];
    final urls = [
      for (final title in _titles) wikiUrl(one([wikipedia, wikibooks]), title),
      'https://EN.wikipedia.org:443/wiki/A%C5%BB%zz%ff_b?x=1#part',
      'https://en.wikipedia.org/w/A',
      'https://example.com/wiki/A',
      'no address',
    ];
    final cases = [
      for (var i = 0; i < 60; i++)
        (some(4), some(4), [for (var left = 4; left > 0; left--) one(urls)]),
    ];
    final python =
        (await askPython('wiki_twin.py', {
              'answers': answers,
              'cases': [
                for (final (at, (titles, queries, of)) in cases.indexed)
                  ['${folder.path}/python$at', titles, queries, of],
              ],
            }))!
            as List;
    var pages = 0;
    for (final (at, (titles, queries, of)) in cases.indexed) {
      final home = Directory('${folder.path}/dart$at')..createSync();
      final asked = <String>[];
      final wiki = Wiki(
        Directory('${home.path}/wiki'),
        Sources(Directory('${home.path}/sources'), warn: printOnFailure),
        fetch: (url) async {
          asked.add(url);
          final sum = utf8.encode(url).fold(0, (sum, byte) => sum + byte);
          return utf8.encode(answers[sum % answers.length]);
        },
      );
      final found = await wiki.candidates(titles, queries);
      final seeded = [for (final page in found) wiki.seed(page)];
      for (final url in of) {
        await wiki.reseed(url);
      }
      pages += found.length;
      final said = <String, Object?>{
        'found': [
          for (final page in found)
            [page.host, page.title, page.text, page.isExact, page.url],
        ],
        'seeded': [
          for (final (:url, :title, :text) in seeded) [url, title, text],
        ],
        'articles': [
          for (final url in of)
            switch (wikiArticle(url)) {
              (final host, final title) => [host, title],
              null => null,
            },
        ],
        'asked': asked,
      };
      for (final MapEntry(:key, :value) in (python[at] as Json).entries) {
        expect(said[key], value, reason: '$key of case $at');
      }
      expect(filesOf(home), filesOf(Directory('${folder.path}/python$at')));
    }
    expect(pages, greaterThan(30));
  });

  test('another site is never asked', () {
    expect(() => wikiGet('https://example.com/w/api.php'), throwsArgumentError);
  });
}
