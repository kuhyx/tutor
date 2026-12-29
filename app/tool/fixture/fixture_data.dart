/// Contract-shaped fixture data for screenshots: a drafted subject, an
/// active one with cards, a live session mid-turn, history and stats.
library;

import 'fixture_sessions.dart';

Map<String, Object?> _card(String module, int order, String front) => {
  'module': module,
  'order': order,
  'front': front,
  'back': 'The answer to "$front", in at most thirty words.',
  'source': 'https://en.wikipedia.org/wiki/Four-stroke_engine',
  'excerpt':
      'The four strokes are intake, compression, combustion and exhaust, '
      'repeated twice per crankshaft revolution pair.',
  'rev': 1,
  'origin': 'generated',
};

Map<String, Object?> _module(
  String id,
  String title,
  String status, {
  List<String> requires = const [],
  double recall = 0,
  int cards = 0,
}) => {
  'id': id,
  'title': title,
  'summary': 'What $title covers, in one or two sentences.',
  'requires': requires,
  'depth': 1,
  'status': status,
  'recall': recall,
  'cards': cards,
};

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

/// The fixture tree under `tutor/v1-e2e`, relative to [now] (ms).
Map<String, Object?> fixtureTree(int now) {
  const day = 86400000;
  return {
    'meta': {'schema': 1, 'min_client': 1},
    'rev': {'catalog': 7, 'stats': 3},
    'prefs': {'current_subject': 'car'},
    'live': {
      'session': fixtureLiveSid,
      'subject': 'car',
      'card': 'eng-strokes',
    },
    'presence': {
      'workers': {
        'w': {
          'host': 'pc',
          'pid': 1,
          'version': '1',
          'started': now,
          'beat': now,
        },
      },
    },
    'stats': {
      'today': {
        'day': '2026-10-12',
        'credited_minutes': 23,
        'active_minutes': 31,
        'target': 60,
        'new': 4,
      },
      'days': {
        for (var i = 13; i >= 0; i--)
          _day(DateTime.utc(2026, 10, 12 - i)): {
            'minutes': (i * 7) % 61,
            'taught': i % 3,
            'reviews': (i * 5) % 17,
          },
      },
      // Mon 10-12: 20 banked from the weekend pays Tue and part of Wed.
      'forecast': {
        'day': '2026-10-12',
        'quota': 30,
        'carry': 10,
        'left': 0,
        'bank': 20,
        'cap': 100,
        // To the month's end (10-31), as the worker sends it.
        'quotas': [
          ...[15, 15, 15, 30, 50, 50, 30, 15, 15, 15, 30, 50, 50, 30],
          ...[15, 15, 15, 30, 50],
        ],
        // Thu 10-01 to Sun 10-11: met when `days` paid as much.
        'past': [15, 30, 50, 50, 30, 15, 15, 15, 30, 50, 50],
      },
    },
    'subjects': {
      'car': {
        'meta': {
          'title': 'How a car works',
          'goal': 'I want to learn how a car works',
          'status': 'active',
          'created': now - 3 * day,
          'plan_rev': 2,
          'rev': 4,
          'origin': 'generated',
        },
        'plan': {
          'rev': 2,
          'status': 'approved',
          'notes': 'Engine first: everything else is driven by it.',
          'modules': [
            _module(
              'engine',
              'The four-stroke engine',
              'mastered',
              recall: 0.85,
              cards: 3,
            ),
            _module(
              'fuel',
              'Fuel and ignition',
              'ready',
              requires: ['engine'],
              recall: 0.33,
              cards: 3,
            ),
            _module(
              'drivetrain',
              'Clutch, gearbox, drivetrain',
              'locked',
              requires: ['engine'],
            ),
            _module('brakes', 'Brakes', 'failed', requires: ['drivetrain']),
          ],
        },
        'cards': {
          'eng-strokes': {
            ..._card('engine', 1, 'What are the four strokes?'),
            'code': fixtureSkeleton,
          },
          'eng-crank': {
            ..._card('engine', 2, 'What does the crankshaft do?'),
            'visual': fixtureVisual,
          },
          'eng-valves': _card('engine', 3, 'What opens the valves?'),
          'fuel-spark': _card('fuel', 1, 'What ignites the mixture?'),
        },
        'concepts': [
          {'name': 'intake stroke', 'at': now - day},
          {'name': 'compression ratio', 'at': now - day},
        ],
      },
      'garden': {
        'meta': {
          'title': 'Vegetable gardening',
          'goal': 'I want to grow vegetables on a balcony',
          'status': 'draft',
          'created': now - day,
          'plan_rev': 1,
          'rev': 1,
          'origin': 'generated',
        },
        'plan': {
          'rev': 1,
          'status': 'draft',
          'notes': 'Soil and light come before choosing plants.',
          'modules': [
            _module('light', 'Light and orientation', 'locked'),
            _module('soil', 'Soil and containers', 'locked'),
            _module('water', 'Watering', 'locked', requires: ['soil']),
            _module(
              'plants',
              'Choosing plants',
              'locked',
              requires: ['light', 'soil'],
            ),
          ],
        },
      },
    },
    ...fixtureSessions(now),
  };
}

/// A card's code skeleton (curriculum §3), long lines included: it wraps.
const fixtureSkeleton =
    'function fourStrokes(cycle: Stroke[]): Stroke[] {\n'
    '  const order: Stroke[] = '
    '["intake", "compression", "combustion", "exhaust"];\n'
    '  for (const stroke of order) {\n'
    '    // TODO: push the stroke, twice per crankshaft revolution pair\n'
    '  }\n'
    '  return cycle;\n'
    '}';

/// A card's drawing: a crank that turns, the piston following it.
const Map<String, Object?> fixtureVisual = {
  'side': 'back',
  'figure': {
    'title': 'The crank turns, the piston slides',
    'x': [-1.5, 5],
    'y': [-1.5, 1.5],
    'equal': true,
    'params': [
      {'name': 'a', 'label': 'angle', 'min': 0, 'max': 6.28, 'value': 1},
    ],
    'items': [
      {
        'kind': 'circle',
        'at': [
          [0, 0],
        ],
        'r': 1,
      },
      {
        'kind': 'line',
        'at': [
          [0, 0],
          ['cos(a)', 'sin(a)'],
          ['cos(a)+sqrt(9-sin(a)*sin(a))', 0],
        ],
      },
    ],
  },
};

/// Cards taught a month ago (so they are due for review now).
const fixtureTaught = ['eng-strokes', 'eng-crank', 'eng-valves'];
