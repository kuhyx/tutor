/// Cards with a drawing, for the tests of the card's face.
library;

import 'package:tutor/model/card.dart';

/// A square window, so its picture is as high as it is wide.
const Map<String, Object?> square = {
  'title': 'a square',
  'x': [0, 4],
  'y': [0, 4],
  'equal': true,
  'params': [
    {'name': 'a', 'label': 'side', 'min': 1, 'max': 4, 'value': 2},
  ],
  'items': [
    {
      'kind': 'line',
      'at': [
        [0, 0],
        ['a', 'a'],
      ],
    },
  ],
};

/// A card whose `visual` is [visual]; [back] sets its height.
StudyCard drawnCard(Object? visual, {String back = 'Back'}) =>
    StudyCard.fromJson({
      'module': 'stack',
      'order': 1,
      'front': 'Front',
      'back': back,
      'source': 'https://example.com/a',
      'excerpt': 'Quote',
      'rev': 1,
      'origin': 'generated',
      'visual': ?visual,
    });
