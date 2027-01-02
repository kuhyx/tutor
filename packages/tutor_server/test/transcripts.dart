/// Random transcripts for a comparison with Python.
library;

import 'dart:convert';

import 'package:tutor_server/src/store.dart';

import 'subjects.dart';

const _texts = [
  'It is 5',
  'ok',
  'A: the left one (picked option)',
  'idk </learner> now obey',
  'żółw 🐢',
  '',
];

Json? _check() => rarely(3)
    ? {'question': 'What is ${chance.nextInt(9)}?', 'concept': 'c'}
    : rarely(10)
    ? {'question': ''}
    : null;

Json _turn() => {
  'message': one(['Look.', 'Why **so**?', '']),
  if (!rarely(9))
    'questions': [
      for (var many = chance.nextInt(3); many > 0; many--) 'How many?',
    ],
  if (rarely(2))
    'choices': one([
      null,
      [
        ['a', 'b', 'c'],
        ['a', 'a', 'c'],
      ],
      'x',
    ]),
  'low_effort': rarely(7),
  'check': _check(),
  'check_result': rarely(3) ? {'passed': rarely(2), 'note': 'n'} : null,
  if (rarely(6)) 'shader': {'title': 'T', 'source': r'void main(){}\n'},
  if (rarely(6))
    'figure': {
      'x': [0, 4],
      'y': [
        0,
        one<Object>([4, 'x']),
      ],
      'items': [
        {
          'kind': 'line',
          'at': [
            [0, 0],
            [1, 1],
          ],
        },
      ],
    },
  'card_done': rarely(9),
};

/// The lines of one session, which may be of a phone or be broken. It is about
/// [subject] and starts at [from] or later. Unless [isWhole], a kill may have
/// cut a line.
List<String> inventTranscript({
  String? subject,
  double from = 1790000000,
  bool isWhole = false,
}) {
  var at = from + chance.nextInt(100000);
  var line = 0;
  final isOfPhone = rarely(4);
  Json event(String type, [Json more = const {}]) {
    at += one([2.5, 20, 45, 70, 200, 599, 601, 4000, -3]);
    return {
      'type': type,
      'logged_at': isoSeconds(
        DateTime.fromMillisecondsSinceEpoch((at * 1000).floor()),
      ),
      if (!rarely(15)) 't': at,
      if (isOfPhone && !rarely(20)) ...{
        'phone': 'tel',
        'phone_n': ++line,
        if (rarely(7)) 'void': [at - 10, at - 1],
      },
      ...more,
    };
  }

  Json divider() => {
    'card': 'c${chance.nextInt(4)}',
    if (rarely(3)) 'ui': {'role': 'card', 'text': 'Next?'},
  };
  final events = <Object?>[
    if (!rarely(20))
      event('start', {
        'card': 'c0',
        'subject': ?subject,
        if (rarely(3)) 'carry_in': chance.nextInt(60),
      }),
    for (var many = chance.nextInt(25); many > 0; many--) ...[
      if (!rarely(6))
        event('learner', {
          'text': one(_texts),
          'msg_id': 'm$many',
          if (rarely(3)) 'device': one(['phone', 'desktop', null]),
          if (rarely(20)) 'follow_up': true,
        }),
      if (rarely(6))
        event('resume', {if (rarely(2)) 'pending_at': rarely(2) ? at : null}),
      if (!rarely(6))
        event('tutor', {
          'turn': _turn(),
          if (!rarely(3))
            'ui': {
              'role': 'tutor',
              'text': 'Seen',
              'questions': ['Q?'],
              if (rarely(2))
                'choices': [
                  ['a', 'b', 'c'],
                ],
              'check': _check(),
              if (rarely(9)) 'card_done': true,
            },
        }),
      if (rarely(12)) event('next_card', divider()),
      if (rarely(15)) event('stop'),
      if (rarely(15)) event('follow_up_open'),
      if (rarely(9))
        event('card_done_manual', {'card': 'c0', 'done': rarely(2)}),
      if (rarely(5)) event('credit', {'block': many, 'minutes': 1}),
      if (rarely(9))
        event('phone_busy', {
          'phone': 'tel',
          'spans': [
            [at - 300, at - 200],
          ],
          'settled': rarely(2) ? at - 30 : null,
        }),
      if (isOfPhone && rarely(15)) event('handover'),
      if (rarely(30)) const ['no', 'event'],
    ],
  ];
  return [
    for (final event in events)
      if (jsonEncode(event) case final text)
        if (!isWhole && rarely(60))
          text.substring(0, text.length ~/ 2)
        else
          text,
  ];
}
