/// The code that needs no other: the same answers as in Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/card_style.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/draft_scan.dart';
import 'package:tutor_server/src/html_text.dart';
import 'package:tutor_server/src/module_rows.dart';
import 'package:tutor_server/src/path_prompt.dart';
import 'package:tutor_server/src/phone_index.dart';
import 'package:tutor_server/src/quality.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/store.dart';

import 'twin.dart';

const _words = [
  'What is the formula',
  'and how',
  'oraz dlaczego',
  '?',
  'usually',
  'Często', //
  'how often', 'stands for', 'skrót', 'wzór', 'obliczamy', 'which three', //
  'What are the two', 'jakie są trzy', 'in three words', 'which phrase', //
  'says', '=', '√', r'\frac', 'x²', 'TCP', 'tcps', 'self-attention', //
  'self  attention', 'Żółć', 'żółcią', ',', '\n', '.', 'seven words', '', //
];
const _html = [
  '<p>', '</p>', '<div class="a>b">', '<br/>', '<script>var a = "<p>";', //
  '</script>', '<style>x</style>', '<!-- a -->', '<!doctype html>', '&amp;', //
  '&nbsp;', '&eacute', '&#8217;', '&#x2014;', '&bogus;', '“quoted”', '[12]', //
  '[citation needed]', 'Straße', ' \u00a0 ', 'é', 'e\u0301', '<', 'a < b', //
  '</', '<noscript>n</noscript>', '<pre> x\n y</pre>', 'text', '\n', 'KOT', //
];

/// JSON values come back from JSON, as from Python.
Object? _plain(Object? value) => jsonDecode(jsonEncode(value));

void main() {
  final chance = Random(9);
  T one<T>(List<T> all) => all[chance.nextInt(all.length)];
  bool comes(int percent) => chance.nextInt(100) < percent;
  String text(List<String> bits, int most) =>
      [for (var left = chance.nextInt(most); left >= 0; left--) one(bits)]
          .join(comes(70) ? ' ' : '');

  Object? style() => one<Object?>([' short ', '', null, 3, 'No lists.\n']);
  Object? names() => one<Object?>([
    null, 'TCP', <Object?>[], ['TCP', ' self attention ', 4, ''], ['żółć'], //
  ]);
  Json profile() => {
    if (comes(70)) 'card_style': style(),
    if (comes(70)) 'never_name': names(),
    if (comes(60)) 'max_cards': one<Object?>([0, -1, 5, '4', null, 2.5]),
    if (comes(50))
      'module_style': one<Object?>([
        null,
        'x',
        {'one': 'x'},
        {'two': <String, Object?>{}},
        {
          'one': {'card_style': 'Of one.', 'max_cards': 2},
        },
      ]),
  };
  List<Object?> lines() => [
    for (var left = chance.nextInt(4); left > 0; left--)
      one<Object?>(['a', 'ż', 3, null, true, 1.5]),
  ];

  late final folder = Directory.systemTemp.createTempSync('tutor');
  tearDownAll(() => folder.deleteSync(recursive: true));

  test('the base of the server is as in Python', () async {
    const key = 'the key';
    final styles = [
      {
        'profile': null,
        'texts': ['TCP'],
      },
      for (var at = 0; at < 400; at++)
        {
          'profile': profile(),
          'texts': [text(_words, 6), text(_words, 6)],
        },
    ];
    final cards = [
      for (var at = 0; at < 3000; at++)
        {
          'front': text(_words, 7),
          'back': text(_words, 7),
          'mnemonic': one(['', ' ', 'aid']),
          'hard': comes(30),
          'requires': one<Object?>([
            null,
            <String>[],
            ['a'],
          ]),
        },
    ];
    final states = [
      for (var at = 0; at < 80; at++)
        {
          'now': 1798800000.5,
          'make': [
            for (var left = chance.nextInt(9); left > 0; left--)
              [
                one(['math', 'sql']),
                one(['one', 'żółw']),
                comes(60),
                1798800000.25 + chance.nextInt(900000) - 800000,
                if (comes(70)) key else 'another key',
              ],
          ],
          'odd': [
            if (comes(30)) 'no row',
            if (comes(30)) {'kind': 'other', 'detail': <String, Object?>{}},
            if (comes(30)) {'kind': 'module_state', 'detail': 4},
            if (comes(30))
              {
                'kind': 'module_state',
                'detail': {'at': 12, 'subject': 'math', 'module': null},
              },
          ],
        },
    ];
    final drafts = [
      for (var at = 0; at < 300; at++)
        () {
          final whole = jsonEncode({
            if (comes(40))
              'kind': {
                'message': 'no',
                'images': [1],
              },
            if (comes(90))
              'images': one<Object?>([
                null,
                <Object?>[],
                ['a'],
                'x',
              ]),
            'message': one<Object?>([
              'a "quoted" \\ \n text',
              '😀 and ż',
              '',
              null,
              r'\\u12 \ud83d',
            ]),
            'done': true,
          });
          // Python writes the other letters as escapes.
          final sent = comes(50)
              ? whole
              : whole.replaceAllMapped(
                  RegExp(r'[^\x00-\x7f]'),
                  (sign) =>
                      '\\u${sign[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
                );
          final pieces = <String>[];
          for (var from = 0; from < sent.length;) {
            var to = min(sent.length, from + 1 + chance.nextInt(6));
            // A sign of two units never comes in two pieces.
            if (to < sent.length && (sent.codeUnitAt(to) & 0xfc00) == 0xdc00) {
              to++;
            }
            pieces.add(sent.substring(from, to));
            from = to;
          }
          return pieces;
        }(),
    ];
    final paths = [
      null,
      <String, Object?>{},
      for (var at = 0; at < 200; at++)
        <String, Object?>{
          'opening': one<Object?>(['Why?', null, 4]),
          if (comes(60)) 'probes': lines(),
          if (comes(60)) 'misconception': one<Object?>(['m', '', null]),
          if (comes(60)) 'correction': 'c',
          if (comes(60)) 'hints': one<Object?>([lines(), 'no list']),
          if (comes(60)) 'tell': lines(),
          if (comes(60)) 'pass_criterion': 'p',
          if (comes(60)) 'typed_follow_up': one<Object?>([true, false, 0]),
        },
    ];
    final html = [for (var at = 0; at < 2500; at++) text(_html, 9)];
    final times = [
      for (final sent in [null, 999.0, 700.0, 699.0, 1001.0, 1000.0, -172000.0])
        [1000.0, sent],
      [200000.0, 27200.0],
      [200000.0, 27199.0],
    ];
    final phones = [
      for (var at = 0; at < 30; at++)
        [
          '2026-${chance.nextInt(9)}',
          one(['a', 'ż']),
          comes(50),
        ],
    ];

    final python =
        (await askPython('base_twin.py', {
              'folder': folder.path,
              'key': key,
              'styles': styles,
              'cards': cards,
              'states': states,
              'drafts': drafts,
              'paths': paths,
              'html': html,
              'times': times,
              'phone': phones,
            }))!
            as Json;
    expect(python['here'], isNot(contains('/src/tutor/')));

    void same<T>(String name, List<T> cases, Object? Function(T) ours) {
      final theirs = python[name]! as List<Object?>;
      for (final (at, one) in cases.indexed) {
        expect(
          _plain(ours(one)),
          theirs[at],
          reason: '$name $at: ${jsonEncode(one)}',
        );
      }
    }

    same('styles', styles, (one) {
      final profile = one['profile'] as Json?;
      final laid = profileOfModule(profile, 'one');
      final words = bannedWords(profile);
      return [
        cardStyle(profile),
        cardLimit(profile, 7),
        words,
        namedIn(words, one['texts']! as List<String>),
        laid,
        withStyle('text', cardStyle(laid)),
      ];
    });
    same('cards', cards, (one) {
      final found = cardProblems(
        one['front']! as String,
        one['back']! as String,
        mnemonic: one['mnemonic']! as String,
        hard: one['hard']! as bool,
        requires: one['requires'] as List<String>?,
      );
      return [
        [
          for (final (:rule, :why) in found) [rule, why],
        ],
        describeProblems(found),
      ];
    });
    same('states', states, (one) {
      final rows = <Object?>[];
      for (final made in one['make']! as List<List<Object>>) {
        final [subject, module, done, at, signer] = made;
        rows.add(
          moduleRow(
            rows,
            (subject as String, module as String),
            isDone: done as bool,
            at: at as double,
            key: utf8.encode(signer as String),
          ),
        );
      }
      rows.addAll(one['odd']! as List<Object?>);
      final signer = utf8.encode(key);
      return [
        rows,
        [
          for (final MapEntry(key: (subject, module), value: isDone)
              in latestStates(rows, signer).entries)
            [subject, module, isDone],
        ],
        [
          for (final (subject, module) in shadowedModules(
            rows,
            signer,
            one['now']! as double,
          ))
            [subject, module],
        ]..sort((a, b) => '$a'.compareTo('$b')),
      ];
    });
    same('drafts', drafts, (pieces) {
      final scan = DraftScanner(warn: (_) {});
      return [
        for (final piece in pieces)
          () {
            scan.feed(piece);
            return [scan.pictures.name, scan.draft];
          }(),
      ];
    });
    same('paths', paths, pathSection);
    same('html', html, (one) => [htmlText(one), normaliseSource(one)]);
    same('times', times, (one) {
      return [replyTime(one[0]!, one[1]), activityTime(one[0]!, one[1])];
    });

    final sessions = Directory('${folder.path}/dart/sessions')
      ..createSync(recursive: true);
    final index = PhoneIndex(sessions, warn: fail);
    final said = [
      for (final [id as String, device as String, isDue as bool] in phones)
        () {
          index.write(id, device, isDue: isDue);
          return [index.newest(device), index.read()];
        }(),
    ];
    expect([_plain(said), index.file.readAsStringSync()], python['phone']);
  });
}
