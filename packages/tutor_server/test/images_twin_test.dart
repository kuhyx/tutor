/// The pictures of Commons: the same questions, credit and files as in Python,
/// on a made-up Commons.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/commons.dart';
import 'package:tutor_server/src/images.dart';
import 'package:tutor_server/src/store.dart';

import 'subjects.dart' show chance, one, rarely;
import 'twin.dart';

const _names = [
  'File:I/O modules.png', 'File:Żółw on a graph.JPG', 'IO module', //
  'File:Graphs of the mass.svg', 'File:4-20 mA loop.png',
];
const _terms = [
  'I/O module', 'graph', 'Graphs  mass', '4-20 mA loop of a "sensor"', //
  'żółw graph node', 'the of', 'ż/b i/o\u00a0K/s', 'loop mass graph',
];
const List<String> _texts = [
  ..._terms,
  '<b>A&amp;B</b> glass masses ms mas 😀s',
  ' <a\nhref="x">one</a>&nbsp;two < three ',
  '',
];

const _pictures = <List<int>>[
  [0x89, 0x50, 0x4e, 0x47, 1, 2],
  [0x52, 0x49, 0x46, 0x46, 1, 2, 3, 4, 0x57, 0x45, 0x42, 0x50, 9],
  [0x47, 0x49, 0x46, 0x38, 0x39],
  [0xff, 0xd8, 0xff],
  [],
];

Json _page(int at) => {
  'title': one(_names),
  if (!rarely()) 'index': chance.nextInt(4),
  if (!rarely())
    'imageinfo': [
      {
        'mime': one(['image/png', 'image/jpeg', 'image/svg+xml', 'video/ogg']),
        if (!rarely())
          'thumburl':
              'https://upload.wikimedia.org/$at${one(['.png', '.PNG?a=1', '.svg.jpg', ''])}',
        if (!rarely()) 'descriptionurl': 'https://commons.wikimedia.org/$at',
        if (!rarely())
          'extmetadata': {
            'ImageDescription': {'value': '<p>${one(_terms)} ${one(_terms)}'},
            'Categories': {'value': one(_terms)},
            if (!rarely(3)) 'Artist': {'value': '<a>Zoë &amp; co</a> '},
            if (!rarely(3)) 'LicenseShortName': {'value': 'CC BY 4.0'},
            if (!rarely(3)) 'LicenseUrl': {'value': 4},
          },
      },
    ],
};

String _answer() => jsonEncode(switch (chance.nextInt(12)) {
  0 => {
    'error': {'code': 'cirrussearch-too-busy-error'},
  },
  1 => {
    'error': {'code': 'other'},
  },
  2 || 3 => {'batchcomplete': ''},
  _ => {
    'query': {
      'pages': {
        for (var at = 0; at < 1 + chance.nextInt(5); at++) '$at': _page(at),
      },
    },
  },
});

/// The bytes of each file below [root].
Map<String, String> _bytesOf(Directory root) => {
  if (root.existsSync())
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length): base64Encode(
        file.readAsBytesSync(),
      ),
};

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_images'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('the pictures and the files are as in Python', () async {
    final answers = [for (var i = 0; i < 97; i++) _answer()];
    final cases = [
      for (var i = 0; i < 120; i++)
        [
          for (var step = 0; step < 6; step++)
            (one(_terms), 1790000000.0 + step * one([10, 50000, 90000])),
        ],
    ];
    final python =
        (await askPython('images_twin.py', {
              'answers': answers,
              'pictures': _pictures,
              'texts': _texts,
              'cases': [
                for (final (at, steps) in cases.indexed)
                  [
                    '${folder.path}/python$at',
                    [
                      for (final (term, now) in steps) [term, now],
                    ],
                  ],
              ],
            }))!
            as Json;
    for (final (at, text) in _texts.indexed) {
      expect([
        [...commonsWords(text)]..sort(compareByCodePoint),
        commonsField({
          'extmetadata': {
            'x': {'value': text},
          },
        }, 'x'),
      ], (python['words']! as List)[at]);
    }
    var pictures = 0;
    for (final (at, steps) in cases.indexed) {
      final home = Directory('${folder.path}/dart$at');
      final asked = <String>[];
      var now = 0.0;
      final images = Images(
        home,
        clock: () => DateTime.fromMillisecondsSinceEpoch((now * 1000).round()),
        commons: Commons(
          wait: (_) async {},
          fetch: (url) async {
            asked.add(url);
            final sum = utf8.encode(url).fold(0, (sum, byte) => sum + byte);
            return url.contains('/w/api.php?')
                ? utf8.encode(answers[sum % answers.length])
                : _pictures[sum % _pictures.length];
          },
        ),
      );
      final found = <Object?>[];
      for (final (term, time) in steps) {
        now = time;
        try {
          final image = await images.find(term);
          if (image != null) pictures++;
          found.add(image == null ? null : [image.json, images.block(image)]);
        } on CommonsRefusal catch (error) {
          printOnFailure('refused: $error');
          found.add('$error');
        }
      }
      expect([found, asked], (python['said']! as List)[at], reason: '$at');
      expect(_bytesOf(home), _bytesOf(Directory('${folder.path}/python$at')));
    }
    expect(pictures, greaterThan(40));
  });

  test('another site is never asked', () {
    for (final url in [
      'https://example.com/a.png',
      'http://upload.wikimedia.org/a.png',
      'file:///etc/passwd',
    ]) {
      expect(() => commonsGet(url), throwsArgumentError);
    }
  });
}
