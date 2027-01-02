/// The JSON schema of a turn, which the model has to fill in.
library;

import 'package:tutor_server/src/card_edits.dart';
import 'package:tutor_server/src/crop.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';

/// The parts that a circuit may have.
const elementKinds = [
  'dc_source', 'ac_source', 'switch', 'push_button', 'resistor', 'lamp', //
  'led', 'coil', 'relay_contact', 'capacitor', 'diode', 'fuse', 'motor',
];

/// What each turn must have. The schema asks for more, but a turn without the
/// other fields is still read.
const requiredTurnFields = [
  'message', 'questions', 'low_effort', 'check', 'check_result', 'images', //
  'diagram', 'concepts_mastered', 'card_done',
];

const Json _text = {'type': 'string'};
const Json _flag = {'type': 'boolean'};
const Json _none = {'type': 'null'};
const Json _imageRequest = {
  'type': 'object',
  'properties': {
    'terms': {'type': 'array', 'items': _text},
  },
  'required': ['terms'],
  'additionalProperties': false,
};
const _imagesHelp =
    'One entry per picture wanted, with NO limit on how many. Each entry is '
    '{"terms": [...]}: 1 to 3 alternative Commons search terms for the SAME '
    'thing, best first (2-3 plain words each); the app uses the first that '
    'finds a picture you then approve. A plain string is one term. In the '
    'picture-check reply instead: the pictures to keep, each its number as a '
    'string ("1", shown whole) or {"picture": "1", "crop": [left, top, '
    "right, bottom]} to show only that part, in percent of the picture's "
    'width and height.';
const _choicesHelp =
    'One entry per `questions` entry, same order. A question with one right '
    'answer: exactly 3 short answers (each at most 12 words), the right one '
    'and two plausible wrong ones, mixed, none marked. An open question '
    '(diagnose, why, explain): [].';
const Json _element = {
  'type': 'object',
  'properties': {
    'kind': {'type': 'string', 'enum': elementKinds},
    'label': _text,
  },
  'required': ['kind', 'label'],
  'additionalProperties': false,
};
const Json _circuit = {
  'type': 'object',
  'properties': {
    'name': _text,
    'source': {
      'type': 'object',
      'properties': {
        'kind': {
          'type': 'string',
          'enum': ['dc_source', 'ac_source'],
        },
        'label': _text,
      },
      'required': ['kind', 'label'],
      'additionalProperties': false,
    },
    'elements': {'type': 'array', 'items': _element},
  },
  'required': ['name', 'source', 'elements'],
  'additionalProperties': false,
};

/// The schema. The order of its keys is the order of writing: `images` is
/// before `message`, so a turn without a picture shows its text as it comes.
const Json turnSchema = {
  'type': 'object',
  'properties': {
    'images': {
      'type': 'array',
      'description': _imagesHelp,
      'items': {
        'anyOf': [_imageRequest, cropSchema, _text],
      },
    },
    'message': _text,
    'questions': {'type': 'array', 'items': _text},
    'choices': {
      'type': 'array',
      'description': _choicesHelp,
      'items': {'type': 'array', 'items': _text},
    },
    'low_effort': _flag,
    'check': {
      'anyOf': [
        {
          'type': 'object',
          'properties': {'question': _text, 'concept': _text},
          'required': ['question', 'concept'],
          'additionalProperties': false,
        },
        _none,
      ],
    },
    'check_result': {
      'anyOf': [
        {
          'type': 'object',
          'properties': {'passed': _flag, 'feedback': _text},
          'required': ['passed', 'feedback'],
          'additionalProperties': false,
        },
        _none,
      ],
    },
    'diagram': {
      'anyOf': [
        {
          'type': 'object',
          'properties': {
            'title': _text,
            'circuits': {'type': 'array', 'items': _circuit},
          },
          'required': ['title', 'circuits'],
          'additionalProperties': false,
        },
        _none,
      ],
    },
    'shader': {
      'anyOf': [shaderSchema, _none],
    },
    'figure': {
      'anyOf': [figureSchema, _none],
    },
    'concepts_mastered': {'type': 'array', 'items': _text},
    'card_done': _flag,
    'card_edits': cardEditsSchema,
  },
  'required': [
    ...requiredTurnFields, 'choices', 'shader', 'figure', 'card_edits', //
  ],
  'additionalProperties': false,
};
