/// Made-up answers of the model for a comparison of the engine with Python.
library;

import 'package:tutor_server/src/store.dart';

import 'subjects.dart';

/// Ids that a card of a made-up subject may have.
final List<String> cardIds = [
  for (var module = 0; module < 3; module++)
    for (var order = 1; order < 4; order++) 'c$module-$order',
];

Json _edit() => {
  'op': one([
    'edit', 'add', 'remove', 'remove', 'mnemonic', 'visual', 'split', //
    'prereq', 'requires', 'move', 'next', 'next', 'app', 'odd',
  ]),
  if (!rarely(3)) 'card': rarely(3) ? one(cardIds) : '',
  if (rarely(3)) 'topic': one(['m0', 'm1', 'm9']),
  if (!rarely(4)) ...{
    'front': one(['What is oil for?', 'What is awful here?', 'What is 5?']),
    'back': 'Oil cools the parts.',
    'source': 'https://oil.example/a',
    'quote': 'oil cools the parts of an engine',
  },
  'reason': one(['', 'he says it is bad']),
  'text': one(['', 'Oil is the blood', 'Make the button bigger']),
  if (rarely(3)) one(['before', 'after']): one(cardIds),
  if (rarely(2)) 'ids': [one(cardIds)],
  if (!rarely(3))
    'into': [
      for (final what in ['heat', 'noise'])
        {
          'front': 'What does oil do about $what?',
          'back': 'It takes the $what away.',
          'source': 'https://oil.example/a',
          'quote': 'oil cools the parts of an engine',
        },
    ],
};

Object? _images() => one([
  <Object?>[],
  <Object?>[],
  <Object?>[],
  ['1'],
  [
    ['relay', 'none at all', 'motor'],
    {'picture': 2},
  ],
  [
    ['broken link', 'pump'],
  ],
  [
    {
      'picture': 1,
      'crop': [0.1, 0.1, 0.9, 0.5],
    },
  ],
]);

/// The turn of the model: with a card that ends in one of [ending] turns.
Json inventTurn({int ending = 5}) => {
  'message': one([
    'What is a coil?',
    'Look at the picture: it moves.',
    'Why **so**?',
    if (rarely(5)) ' ',
  ]),
  if (!rarely(40))
    'questions': one([
      <Object?>[],
      ['How many?'],
      ['How many?', 'Why, as the picture shows?'],
    ]),
  'choices': one([
    null,
    [
      ['a', 'b', 'c'],
    ],
  ]),
  'low_effort': rarely(7),
  'check': one([
    null,
    null,
    {'question': 'What is ${chance.nextInt(5)}?', 'concept': 'c'},
    {'question': ''},
  ]),
  'check_result': one([
    null,
    {'passed': true, 'note': 'n'},
    {'passed': true, 'note': ''},
    {'passed': false, 'note': 'n'},
  ]),
  'images': _images(),
  'diagram': one([
    null,
    null,
    {
      'title': one(['bad', 'good']),
      'circuits': <Object?>[],
    },
  ]),
  'concepts_mastered': one([
    <Object?>[],
    ['  Coil ', ''],
  ]),
  'card_done': rarely(ending),
  'shader': null,
  'figure': one([
    null,
    null,
    {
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
  ]),
  'card_edits': [if (rarely(4)) _edit(), if (rarely(12)) _edit()],
};

/// A whole reply: it may fail, be no JSON, or come from a weak model.
Json inventReply({required bool isFree}) => {
  'takes': one([0.5, 3.25, 20]),
  if (rarely(20)) 'restarts': true,
  if (rarely(25)) 'error': 'too slow',
  'backend': isFree
      ? 'free'
      : rarely(5)
      ? 'local'
      : 'claude',
  if (rarely(isFree ? 4 : 30)) ...{
    'turn': null,
    'text': 'I have no tool',
  } else ...{
    'turn': inventTurn(),
    'text': '',
  },
  'trace': [
    if (rarely(3)) {'kind': 'thinking', 'text': 'hm'},
  ],
};
