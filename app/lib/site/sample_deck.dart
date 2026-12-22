/// The deck a first visit opens with: "How learning sticks" and a little
/// computing. Excerpts are verbatim from the named Wikipedia articles
/// (CC BY-SA 4.0), shown with their link.
library;

import 'dart:convert';

const _w = 'https://en.wikipedia.org/wiki';

/// The sample deck file, in the format an uploaded deck has.
final String sampleDeck = jsonEncode({
  'title': 'How learning sticks',
  'cards': [
    {
      'id': 'spaced-repetition',
      'module': 'Memory',
      'front': 'In spaced repetition, which flashcards come up more often?',
      'back': 'The new and the more difficult ones.',
      'source': '$_w/Spaced_repetition',
      'excerpt':
          'Newly introduced and more difficult flashcards are shown more '
          'frequently, while older and less difficult flashcards are shown '
          'less frequently in order to exploit the psychological spacing '
          'effect.',
    },
    {
      'id': 'forgetting-curve',
      'module': 'Memory',
      'front': 'What does the Ebbinghaus forgetting curve measure?',
      'back': 'How memory retention declines over time without review.',
      'source': '$_w/Forgetting_curve',
      'excerpt':
          'The Ebbinghaus forgetting curve measures the decline of memory '
          'retention across time, showing how information is lost when there '
          'is no attempt to retain it.',
    },
    {
      'id': 'testing-effect',
      'module': 'Memory',
      'front': 'What is the testing effect?',
      'back':
          'Long-term memory grows when part of the study time goes to '
          'recalling the material.',
      'source': '$_w/Testing_effect',
      'excerpt':
          'The testing effect suggests long-term memory is increased when '
          'part of the learning period is devoted to retrieving information '
          'from memory.',
    },
    {
      'id': 'binary-search',
      'module': 'Computing',
      'front': 'Why does binary search need a sorted array?',
      'back':
          'Comparing with the middle element only rules out one half when '
          'the order is known.',
      'source': '$_w/Binary_search',
      'excerpt':
          'If they are not equal, the half in which the target cannot lie is '
          'eliminated and the search continues on the remaining half',
    },
    {
      'id': 'hash-table',
      'module': 'Computing',
      'front': 'How does a hash table find the value for a key?',
      'back': 'It hashes the key; the hash says which bucket holds the value.',
      'source': '$_w/Hash_table',
      'excerpt':
          'During lookup, the key is hashed and the resulting hash indicates '
          'where the corresponding value is stored.',
    },
    {
      'id': 'public-key',
      'module': 'Computing',
      'front': 'In public-key cryptography, which key may be published?',
      'back': 'The public key; only the private key must stay secret.',
      'source': '$_w/Public-key_cryptography',
      'excerpt':
          'Security of public-key cryptography depends on keeping the private '
          'key secret; the public key can be openly distributed without '
          'compromising security.',
    },
  ],
});
