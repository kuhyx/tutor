/// The events of the learning log that name no card.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The old lift of the daily cap: kept in the log, and no longer used.
const capLift = 'cap_lift';
const _capMax = 200;
final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// An event that breaks the contract; the reader says why and drops it.
class MalformedEvent implements Exception {
  /// With the [reason].
  const new(this.reason);

  /// What is wrong.
  final String reason;

  @override
  String toString() => reason;
}

/// [raw] as a `cap_lift` with its day, or a `new_cap` with a count to 200.
Json globalEvent(Json raw, Json head) {
  if (head['k'] == capLift) return {...head, 'day': _dayOf(raw['day'])};
  final count = raw['n'];
  if (count is int && count >= 1 && count <= _capMax) {
    return {...head, 'n': count};
  }
  throw MalformedEvent('n ${reprOf(count)}');
}

/// [raw] as a `subject_archive` or `subject_unarchive`: only the subject.
Json subjectEvent(Json raw, Json head) => switch (raw['s']) {
  final String subject when isSlug(subject) => {...head, 's': subject},
  _ => throw const MalformedEvent('bad subject id'),
};

String _dayOf(Object? value) => switch (value) {
  final String day when _day.hasMatch(day) && Day.tryParse(day) != null => day,
  _ => throw MalformedEvent('day ${reprOf(value)}'),
};
