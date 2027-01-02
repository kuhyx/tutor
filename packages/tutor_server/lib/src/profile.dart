/// The words of a subject in the rules of the tutor.
///
/// A profile comes from `profile.json`, or for a new subject from the draft of
/// its plan ([Profile.drafted]). Only an electrical subject gets circuits.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_style.dart';
import 'package:tutor_server/src/profile_texts.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The places in the rules that a subject fills.
const profileSlots = [
  'domain', 'background', 'history', 'prereq_example', 'drill_example', //
  'visuals', 'check_rule', 'concepts', 'specifics', 'textbook', 'analogy',
  'neutral_example',
];

/// The longest text of a slot.
const maxSlot = 8000;
const _maxTerms = 8;
const _maxTerm = 60;
const _maxLine = 300;
const _shortLine = 200;

/// What the `profile` of a plan draft looks like.
const Json profileSchema = {
  'type': 'object',
  'properties': {
    'domain': {'type': 'string'},
    'background': {'type': 'string'},
    'prereq_chain': {'type': 'string'},
    'concepts': {
      'type': 'array',
      'items': {'type': 'string'},
    },
    'analogy': {'type': 'string'},
    'image_terms': {
      'type': 'array',
      'items': {'type': 'string'},
    },
    'electrical': {'type': 'boolean'},
  },
  'required': ['domain', 'background', 'prereq_chain', 'concepts', 'analogy'],
  'additionalProperties': false,
};

/// The profile of one subject.
class Profile {
  /// With the text of each slot.
  const new({
    required this.subject,
    required this.diagrams,
    required this.slots,
    this.style = '',
    this.topicStyles = const [],
  });

  /// A stored one. Throws a [FormatException] when a slot is missing or too
  /// long.
  factory of(Json raw) {
    final bad = [
      for (final name in profileSlots)
        if (raw[name] case final Object? text
            when text is! String || lengthOf(text) > maxSlot)
          name,
    ];
    if (bad.isNotEmpty) {
      throw FormatException(
        'profile slots missing or too long: ${pythonStrOf(bad)}',
      );
    }
    return Profile(
      subject: raw.containsKey('subject') ? pythonStrOf(raw['subject']) : '',
      diagrams: raw['diagrams'] == true,
      slots: {for (final name in profileSlots) name: raw[name]! as String},
      style: cardStyle(raw),
    );
  }

  /// The one of a new [subject], from the `profile` of its plan draft.
  factory drafted(String subject, Json raw) {
    final terms = _quoted(raw['image_terms']);
    final chain = _line(raw, 'prereq_chain', _maxLine);
    final analogy = _line(raw, 'analogy', _maxLine);
    final domain = _line(raw, 'domain', _shortLine);
    final background = _line(raw, 'background', _shortLine);
    final concepts = _quoted(raw['concepts']);
    final electrical = raw['electrical'] == true;
    final first = firstChars(background, 1);
    return Profile(
      subject: subject,
      diagrams: electrical,
      slots: {
        'domain': domain.isEmpty ? subject.replaceAll('-', ' ') : domain,
        'background': background.isEmpty
            ? 'assume NO background in this subject'
            : pythonLower(first) + background.substring(first.length),
        'history': '',
        'prereq_example': chain.isEmpty ? '' : ' (for example $chain)',
        'drill_example': '',
        'visuals': _filled(visualsText, {
          'terms': terms.isEmpty
              ? ''
              : '; these suit this subject: ${terms.join(', ')}',
          'diagram': electrical ? diagramText : noDiagramText,
        }),
        'check_rule':
            ' No design tasks, no scenarios, no "predict what goes wrong", no '
            'extra lines on top of the answer.',
        'concepts': concepts.isEmpty ? '"key term"' : concepts.join(', '),
        'specifics': 'numbers, names, dates',
        'textbook': 'Basic textbook facts you may teach directly',
        'analogy': [
          'concrete everyday analogies',
          if (analogy.isNotEmpty) ' ($analogy, say where they break)',
        ].join(),
        'neutral_example': '',
      },
    );
  }

  /// The id of the subject.
  final String subject;

  /// Whether it has circuits.
  final bool diagrams;

  /// The text of each of [profileSlots].
  final Map<String, String> slots;

  /// How he wants the cards; the changes in a session follow it.
  final String style;

  /// The same for one topic: its title, and the style.
  final List<(String, String)> topicStyles;

  /// This one with the `module_style` of [raw], by the [titles] of the modules.
  Profile withTopics(Json raw, Map<String, String> titles) {
    final table = raw['module_style'];
    if (table is! Json) return this;
    return Profile(
      subject: subject,
      diagrams: diagrams,
      slots: slots,
      style: style,
      topicStyles: [
        for (final MapEntry(key: module, value: over) in table.entries)
          if ((titles[module], over) case (final String title, final Json over))
            if (cardStyle(over) case final said when said.isNotEmpty)
              (title, said),
      ],
    );
  }

  /// As `profile.json` holds it.
  Json toJson() => {
    'subject': subject,
    'diagrams': diagrams,
    ...slots,
    if (style.isNotEmpty) 'card_style': style,
  };
}

final _slot = RegExp(r'\{\{|\}\}|\{(\w+)\}');

/// Python's `str.format` with [words].
String _filled(String text, Map<String, String> words) =>
    text.replaceAllMapped(_slot, (found) {
      final name = found[1];
      return name == null ? found[0]![0] : words[name]!;
    });

List<String> _quoted(Object? items) => [
  if (items is List<Object?>)
    for (final text in items.map(pythonStrOf).where(_isSaid).take(_maxTerms))
      '"${firstChars(splitWords(text).join(' '), _maxTerm)}"',
];

bool _isSaid(String text) => pythonStrip(text).isNotEmpty;

String _line(Json raw, String key, int most) => raw.containsKey(key)
    ? firstChars(splitWords(pythonStrOf(raw[key])).join(' '), most)
    : '';
