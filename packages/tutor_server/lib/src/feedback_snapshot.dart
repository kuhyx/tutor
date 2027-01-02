/// What a feedback report pins down: the message as the page showed it, from
/// the server's own copy, and a short view of what came before.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _before = 2;
const _beforeChars = 400;
const _shown = [
  'questions', 'choices', 'check', 'check_result', 'low_effort', 'shader', //
  'figure',
];

/// The message at [index] of [messages], and what came just before it.
Json feedbackSnapshot(List<Json> messages, int index) {
  final said = messages[index];
  final start = max(0, index - _before);
  return {
    'message': {
      'role': said['role'],
      'text': said.containsKey('text') ? said['text'] : '',
      'images': [
        for (final image in _list(said['images']).cast<Json>())
          {
            'title': image['title'],
            'url': '/media/${pythonStrOf(image['file'])}',
            'page_url': image['page_url'],
          },
      ],
      'diagrams': [
        for (final name in _list(said['diagrams']))
          '/media/${pythonStrOf(name)}',
      ],
      for (final key in ['diagram_title', ..._shown])
        if (pythonTruthOf(said[key])) key: said[key],
    },
    'preceding': [
      for (var at = start; at < index; at++)
        {
          'index': at,
          'role': messages[at]['role'],
          'text': _trim(messages[at]['text'] as String? ?? ''),
        },
    ],
  };
}

List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];

String _trim(String text) {
  final said = pythonStrip(text);
  return lengthOf(said) <= _beforeChars
      ? said
      : '${firstChars(said, _beforeChars - 1)}…';
}
