// The retained gate's queue order (`reviewQueue` with `retained`) against
// contract/retained_queue_vectors.json, the file the worker's
// `retained.queue` runs too (tutor/tests/test_retained.py): the finished
// subjects' (`completed`) due cards first, each part oldest due first, then
// by `subject/card` key.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/log/fsrs_fold.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/model/subject.dart';

List<Map<String, dynamic>> _cases() {
  // `flutter test` runs from app/; the contract dir is the repo root's.
  final here = Directory.current.path;
  final root = here.endsWith('/app') ? Directory.current.parent.path : here;
  final raw = File('$root/contract/retained_queue_vectors.json')
      .readAsStringSync();
  return (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
}

void main() {
  for (final c in _cases()) {
    test(c['name'] as String, () {
      final events = [
        for (final raw
            in (c['events'] as List<dynamic>).cast<Map<String, dynamic>>())
          LoggedEvent(
            dev: raw['dev'] as String,
            eid: raw['eid'] as String,
            event: LogEvent.fromJson(raw),
          ),
      ];
      final subjects = (c['subjects'] as Map<String, dynamic>)
          .cast<String, Map<String, dynamic>>();
      final infos = {
        for (final MapEntry(key: s, value: spec) in subjects.entries)
          for (final MapEntry(:key, :value)
              in (spec['cards'] as Map<String, dynamic>).entries)
            '$s/$key': CardInfo(
              rev: ((value as Map<String, dynamic>)['rev'] as num).toInt(),
              suspended: value['suspended'] as bool,
            ),
      };
      final retained = {
        for (final MapEntry(key: s, value: spec) in subjects.entries)
          if (SubjectStatus.parse(spec['status'] as String) ==
              SubjectStatus.completed)
            s,
      };
      final folded = fold(events, infos);
      for (final check
          in (c['checks'] as List<dynamic>).cast<Map<String, dynamic>>()) {
        final now = DateTime.fromMillisecondsSinceEpoch(
          (check['now'] as num).toInt(),
          isUtc: true,
        );
        final queue = reviewQueue(folded, infos, now, retained: retained);
        expect([for (final d in queue) d.key], check['queue']);
        expect([
          for (final d in queue)
            if (retained.contains(subjectOf(d.key))) d.key,
        ], check['retained']);
      }
    });
  }
}
