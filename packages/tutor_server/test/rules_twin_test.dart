@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:tutor_server/src/deck_rule.dart';
import 'package:tutor_server/src/follow_up_rule.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/struggle_rule.dart';
import 'package:tutor_server/src/system_prompt.dart';
import 'package:tutor_server/src/unit_problems.dart';

import 'twin.dart';

final _random = Random(11);

T _one<T>(List<T> all) => all[_random.nextInt(all.length)];

bool _comes(int percent) => _random.nextInt(100) < percent;

const List<Object?> _odd = [
  null, 0, 1, -3, 2.5, true, '', ' ', "it's", 'Żółć  b', '{terms}', //
];
const _ids = ['a', 'b-1', 'żółć', 'Bad', ''];

String _eid(int at) => '01HZZZZZZZZZZZZZZZZZZZZZ${'$at'.padLeft(2, '0')}';

Json _profile() => {
  'subject': _one(['gpu-mvs', 'x']),
  'draft': {
    for (final key in [
      'domain', 'background', 'prereq_chain', 'analogy', //
      'electrical',
    ])
      if (_comes(80)) key: _comes(60) ? 'Some  words 😀' * 20 : _one(_odd),
    for (final key in ['concepts', 'image_terms'])
      if (_comes(80))
        key: _comes(80)
            ? [for (var i = 0; i < _random.nextInt(11); i++) _one(_odd)]
            : _one(_odd),
  },
  'over': {
    if (_comes(15)) _one(['domain', 'visuals']): _one([null, 5, 'x' * 8001]),
    if (_comes(50)) 'card_style': _one(_odd),
    if (_comes(50)) 'never_name': ['IEC', ' ', 4],
    if (_comes(60))
      'module_style': _one([
        null,
        {
          'm1': {'card_style': 'short'},
          'm2': {'card_style': ' '},
          'm3': 3,
          'm9': {'card_style': 'no title'},
        },
      ]),
  },
  'titles': {'m1': "It's one", 'm2': 'Two', 'm3': 'Three'},
  'struggle': _one(['', r'rule 16 $x']),
};

Json _event() => {
  'k': _one([
    'review', 'review', 'review_undo', 'flag', 'taught', 'untaught', //
    'unchecked', 'checked', 'cap_lift', 'new_cap', 'subject_archive',
    'subject_unarchive', 'other', null,
  ]),
  'at': _comes(90) ? 1000 + _random.nextInt(50) : _one([0, -1, 1.0, 'x', null]),
  if (_comes(95)) 's': _comes(85) ? _one(['a', 'b-1']) : _one(_ids),
  if (_comes(95)) 'c': _comes(85) ? _one(['c1', 'c2']) : _one(_odd),
  if (_comes(90)) 'r': _comes(80) ? 1 + _random.nextInt(4) : _one(_odd),
  if (_comes(70)) 'rev': _one([1, 2, 0, true, 'x']),
  if (_comes(50)) 'dur_ms': _one([900, 1.5, null]),
  if (_comes(50)) 'src': _one(['drill', 'checkin', 'free', 'local', 'x', 4]),
  if (_comes(60)) 'of': _one([_eid(1), 'short', 3]),
  if (_comes(50)) 'reason': _one(['źle 😀' * 120, 7, '']),
  if (_comes(40)) 'session': _one(['s', 3]),
  if (_comes(40)) 'phone': _one([true, 1]),
  if (_comes(60)) 'day': _one(['2026-02-28', '2026-02-30', '2026-2-3', 8]),
  if (_comes(60)) 'n': _one([1, 200, 201, 0, true]),
  'more': 1,
};

List<Object?> _log() => [
  for (final dev in ['pc', 'phone', 'pc'])
    [
      dev,
      {
        for (var at = 0; at < 30; at++)
          _comes(97) ? _eid(_random.nextInt(99)) : 'bad$at': _comes(97)
              ? _event()
              : 5,
      },
    ],
];

Json _problems() => {
  'curriculum': _comes(90)
      ? {
          'claim_order': _one([
            ['u1', 'u2', 'u3'],
            ['u3', 'u1'],
            null,
          ]),
          'units': [
            for (final id in ['u1', 'u2', 'u3'])
              {
                'id': id,
                if (_comes(90))
                  'tags': [
                    _one(['dp', 'tree']),
                    'map',
                  ],
                if (_comes(80))
                  'tutor': {
                    'subject': 'lc',
                    'modules': [
                      _one(['m1', 'm2']),
                    ],
                  },
              },
          ],
        }
      : [1],
  'pool': {
    'problems': [
      for (var at = 0; at < 90; at++)
        {
          'titleSlug': 'p$at',
          if (_comes(90)) 'title': 'P $at',
          'difficulty': _one(['Easy', 'Easy', 'Easy', 'Hard']),
          if (_comes(80)) 'acRate': _one([50, 61.5, null, 70]),
          if (_comes(20)) 'paidOnly': _one([true, false, 0]),
          'topicTags': [
            {
              'slug': _one(['dp', 'tree', 'map', 'bit']),
            },
            {'slug': 'żet'},
            if (_comes(10)) 'x',
          ],
        },
    ],
  },
  'asked': [
    ['lc', 'm1'],
    ['lc', 'm2'],
    ['no', 'm1'],
  ],
};

/// What Python refuses in the relay and the backend, not in this class.
const Set<RequestCode> _elsewhere = {
  RequestCode.sessionLive,
  RequestCode.focusRefused,
  RequestCode.freeUnavailable,
  RequestCode.unknownPrompt,
};

Object? _plain(Object? value) => jsonDecode(jsonEncode(value));

void main() {
  test('rules, profiles and the learning log are as in Python', () async {
    final errors = [
      for (final code in RequestCode.values)
        if (!_elsewhere.contains(code))
          for (final extra in <Json>[
            {},
            {'reason': 'paste_statement'},
            {'next': 'reviews_due', 'reason': 3},
            {'next': 'review_module'},
          ])
            (code, extra),
    ];
    final job = {
      'errors': [
        for (final (code, extra) in errors) [code.word, extra],
      ],
      'profiles': [for (var i = 0; i < 200; i++) _profile()],
      'logs': [for (var i = 0; i < 30; i++) _log()],
      'problems': [for (var i = 0; i < 40; i++) _problems()],
    };
    final python = (await askPython('rules_twin.py', job))! as Json;
    expect([followUpNote, struggleRule, deckRule], python['rules']);
    expect([
      for (final (code, extra) in errors)
        RequestError(code, 'why', extra: extra).result(7),
    ], python['errors']);

    final profiles = python['profiles']! as List<Object?>;
    for (final (at, one) in job['profiles']!.indexed) {
      final of = one as Json;
      final made = Profile.drafted(
        of['subject']! as String,
        of['draft']! as Json,
      ).toJson();
      final stored = {...made, ...of['over']! as Json};
      String said;
      try {
        said = systemPrompt(
          Profile.of(stored).withTopics(stored, (of['titles']! as Json).cast()),
          struggle: of['struggle']! as String,
        );
      } on FormatException catch (error) {
        said = error.message;
      }
      expect([made, said], profiles[at], reason: 'profile $at: $one');
    }

    final logs = python['logs']! as List<Object?>;
    final folder = Directory.systemTemp.createTempSync('tutor_rules');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final (at, one) in job['logs']!.indexed) {
      final log = LearningLog(Directory('${folder.path}/$at'), warn: (_) {});
      final fresh = [
        for (final turn in one as List<Object?>)
          if (turn case [final String dev, final Json events])
            log.mirror(dev, events),
      ];
      expect(
        _plain([
          fresh,
          log.file.readAsStringSync(),
          archivedSubjects(log.read()).toList()..sort(),
        ]),
        logs[at],
        reason: 'log $at',
      );
    }

    final lists = python['problems']! as List<Object?>;
    for (final (at, one) in job['problems']!.indexed) {
      final of = one as Json;
      File written(String name) =>
          File('${folder.path}/$name.json')
            ..writeAsStringSync(jsonEncode(of[name]));
      final problems = UnitProblems(
        curriculum: written('curriculum'),
        pool: written('pool'),
        warn: fail,
      );
      expect(
        [
          for (final ask in of['asked']! as List<Object?>)
            if (ask case [final String subject, final String module])
              problems.of(subject, module),
        ],
        lists[at],
        reason: 'problems $at: $one',
      );
    }
  });
}
