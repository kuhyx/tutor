/// Keeps the log of this PC readable from the last id that a reader has.
///
/// Each reader asks only for ids after the newest one it saw. An event that
/// was stored with a lower id than one before it is then never read: this PC
/// counts it and the phone does not. [freshCopies] gives such events again,
/// with a new id after all the others. Two copies count as one, except for an
/// answer, so an answer is never copied.
library;

import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';

const _copyable = {
  'taught', 'untaught', 'unchecked', 'checked', 'cap_lift', 'new_cap', //
  'subject_archive', 'subject_unarchive',
};

String _content(Json event) => [
  for (final key in ['k', 's', 'c', 'day', 'n', 'at']) '${event[key]}',
].join('\n');

/// The events of [dev] that came after a higher id of its own, and that have
/// no copy above it.
List<Json> strandedEvents(List<Json> events, String dev) {
  final own = [
    for (final event in events)
      if (event['dev'] == dev) (event, event['eid']! as String),
  ];
  final top = <String, String>{};
  for (final (event, id) in own) {
    top.update(
      _content(event),
      (old) => old.compareTo(id) < 0 ? id : old,
      ifAbsent: () => id,
    );
  }
  final out = <Json>[];
  var newest = '';
  for (final (event, id) in own) {
    final isLate = id.compareTo(newest) < 0;
    if (isLate && top[_content(event)]!.compareTo(newest) <= 0) out.add(event);
    if (!isLate) newest = id;
  }
  return out;
}

/// Copies of [strandedEvents] with ids of [ids] after each one of [dev].
List<Json> freshCopies(
  List<Json> events,
  String dev,
  int now,
  UlidGenerator ids, {
  required void Function(String) warn,
}) {
  final todo = strandedEvents(events, dev);
  if (todo.isEmpty) return [];
  final newest = [
    for (final event in events)
      if (event['dev'] == dev) event['eid']! as String,
  ].reduce((one, other) => one.compareTo(other) < 0 ? other : one);
  final floor = max(now, decodeTime(newest) + 1);
  return [
    for (final event in todo)
      if (_copyable.contains(event['k']))
        {...event, 'eid': ids.next(at: floor)}
      else
        ?_kept(event, warn),
  ];
}

Json? _kept(Json event, void Function(String) warn) {
  warn('stranded ${event['k']} ${event['eid']} not re-minted');
  return null;
}
