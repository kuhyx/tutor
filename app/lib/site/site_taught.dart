/// What is taught in the browser build: the event log's `taught` and
/// `untaught`, and the copy of it on the History rows.
library;

import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/site/site_db.dart';

/// The taught cards of [events], as `(subject, card)`.
Future<Set<(String, String)>> taughtCards(EventLog events) async {
  final sorted = await events.all()
    ..sort((a, b) {
      final byAt = a.event.at.compareTo(b.event.at);
      return byAt != 0 ? byAt : a.eid.compareTo(b.eid);
    });
  final taught = <(String, String)>{};
  for (final LoggedEvent(:event) in sorted) {
    if (event is TaughtEvent) taught.add((event.subject, event.card));
    if (event is UntaughtEvent) taught.remove((event.subject, event.card));
  }
  return taught;
}

/// Records [card] as taught at [at] ms, or with `done: false` as not taught;
/// nothing when it is so already.
Future<void> recordTaught(
  EventLog events,
  String subject,
  String card, {
  required int at,
  String? session,
  bool done = true,
}) async {
  if ((await taughtCards(events)).contains((subject, card)) == done) return;
  await events.record(
    done
        ? TaughtEvent(subject: subject, card: card, at: at, session: session)
        : UntaughtEvent(subject: subject, card: card, at: at),
  );
}

/// Sets `done` (taught now, in any session) on every History row's cards.
Future<void> stampDone(SiteDb db, EventLog events) async {
  final taught = await taughtCards(events);
  final rows = db.read('${Paths.root}/session_index') as Json? ?? const {};
  for (final MapEntry(key: sid, value: row) in rows.entries.toList()) {
    var changed = false;
    final cards = [
      for (final c in (row as Json)['cards'] as List? ?? const [])
        {...c as Json, 'done': taught.contains(('${row['subject']}', c['id']))},
    ];
    for (final (i, c) in cards.indexed) {
      changed |= c['done'] != ((row['cards'] as List)[i] as Json)['done'];
    }
    if (changed) {
      db.write('${Paths.root}/session_index/$sid', {...row, 'cards': cards});
    }
  }
}
