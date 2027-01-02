/// The fields of the requests about the focus projects and the interviews.
library;

import 'package:tutor_server/src/relay/field_checks.dart';

const _maxMinutes = 720;
const _maxUrl = 2000;
final _unprintable = RegExp(r'[\p{C}\p{Z}]', unicode: true);
final _address = RegExp('^https?://[^/?#]', caseSensitive: false);
final _localTime = RegExp(
  r'^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$',
);

/// An address of the web; empty clears it and null keeps it.
Object? _workUrl(Object? value) {
  if (value == null || value == '') return value;
  return value is String &&
          lengthOf(value) <= _maxUrl &&
          !_unprintable.hasMatch(value) &&
          _address.hasMatch(value) &&
          Uri.tryParse(value) != null
      ? value
      : refuseField();
}

/// A local time without a zone; seconds may be missing.
Object? _testAt(Object? value) {
  final found = value is String ? _localTime.firstMatch(value) : null;
  if (found == null) refuseField();
  dayField(found[1]);
  final isTime =
      int.parse(found[2]!) < 24 &&
      int.parse(found[3]!) < 60 &&
      int.parse(found[4] ?? '0') < 60;
  return isTime ? value : refuseField();
}

Object? _trip(Object? value) {
  final given = fieldsOf(value);
  final start = dayField(given['start'])! as String;
  final end = dayField(given['end'])! as String;
  return end.compareTo(start) < 0
      ? refuseField()
      : {'start': start, 'end': end};
}

/// A tap, a score, or a short text such as the time of a slot.
Object? _evidence(Object? value) => switch (value) {
  null || bool() => value,
  final num number when number.isFinite => number,
  _ => anyTextUpTo(40)(value),
};

/// All that can be edited, each time: an old app never edits half a project.
final Map<String, FieldCheck> _project = {
  'name': textUpTo(80),
  'start': dayField,
  'end': dayField,
  'replaces': listOf(oneOf({'leetcode', 'reading', 'tutor'}), 1 << 30),
  'daily_minutes': wholeFrom(1, _maxMinutes),
  'unlock_minutes': wholeFrom(0, _maxMinutes),
  'subjects': listOf(slugField, 48),
  'site_patterns': listOf(matching('[A-Za-z0-9*._-]{1,100}'), 20),
  'work_url': _workUrl,
};

/// The fields of each kind.
final Map<String, Map<String, FieldCheck>> focusFields = {
  'focus_status': {},
  'focus_event': {
    'event': oneOf({'start', 'checkin', 'stop', 'card'}),
    // When he tapped; the handler bounds it.
    'ts': wholeFrom(0),
    'platform': oneOf({'phone', 'pc'}),
    // The graded card of a check-in.
    'subject': optionalSlug,
    'card': optionalSlug,
  },
  'focus_create': {
    ..._project,
    'kind': optional(oneOf({'focus', 'interview'}), 'focus'),
    'test_at': optional(_testAt),
    'invite_url': (value) => _workUrl(value) ?? '',
    'trips': listOf(_trip, 20),
    'no_trip': optionalFlag,
  },
  'focus_update': {'id': slugField, ..._project},
  'focus_end': {'id': slugField, 'day': optional(dayField)},
  'focus_evidence': {
    'id': slugField,
    'milestone': matching(r'[a-z_]{2,16}(:\d{4}-\d{2}-\d{2})?'),
    'kind': oneOf({'file', 'tap', 'score', 'slot', 'slot_confirm'}),
    'value': _evidence,
    // The image itself is in the uploads, in so many parts.
    'upload': optional(ulidField),
    'chunks': optional(wholeFrom(1, 16)),
    'sha256': optional(matching('[0-9a-f]{64}')),
    'mime': optional(oneOf({'image/png', 'image/jpeg', 'image/webp'})),
  },
  'focus_trip': {'id': slugField, 'start': dayField, 'end': dayField},
  'focus_weekend': {'id': slugField, 'saturday': dayField, 'trip': flag},
};
