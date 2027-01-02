/// Pays the reviews in the app, on the phone or the PC, as tutor minutes.
///
/// A review earns the time from the card to the answer, at most a minute. One
/// that is too quick, has no time or was taken back earns nothing. The time of
/// one device on one day is summed, each full minute ends at the review that
/// filled it, and the session `review-<YYYYMMDD>-<device>` pays it. The sums
/// are made anew each time and the ledger knows what is paid.
///
/// The drill of this PC pays its own reviews, so those of its device are left
/// out. Only today and yesterday are paid: a review at 23:59 may sync later.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/ledger_tags.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// Faster is a guess.
const minReviewSeconds = 3;

/// One review earns no more.
const maxReviewSeconds = 60;

/// A minute and the review that filled it.
typedef FilledMinute = (BlockReady unit, Json event);

/// The module of a card of a subject; null when nothing tells it.
typedef ModuleOf = String? Function(String subject, String card);

/// What the review [event] earns, in seconds.
double reviewSeconds(Json event) => switch (event['dur_ms']) {
  final int shown when shown / 1000 >= minReviewSeconds =>
    shown / 1000 > maxReviewSeconds
        ? maxReviewSeconds.toDouble()
        : shown / 1000,
  _ => 0,
};

/// The session that pays the reviews of [device] on [day].
String reviewSession(String day, String device) =>
    'review-${day.replaceAll('-', '')}-$device';

List<FilledMinute> _fill(List<Json> reviews) {
  final filled = <FilledMinute>[];
  var total = 0.0;
  for (final event in [...reviews]..sort(byTime)) {
    total += reviewSeconds(event);
    while (total >= (filled.length + 1) * unitSeconds) {
      filled.add((
        (
          block: filled.length + 1,
          activeSeconds: total,
          endedAt: (event['at']! as int) / 1000,
          checksPassed: 0,
          checksTotal: 0,
        ),
        event,
      ));
    }
  }
  return filled;
}

/// The minutes of today and yesterday in [events], by session. [own] is this
/// PC; without it no review can be told from a drill, so there are none.
Map<String, List<FilledMinute>> filledMinutes(
  List<Json> events,
  String own,
  double now,
) {
  if (own.isEmpty) return {};
  final today = localDay(now);
  final since = localDay(today.from - 1).from;
  final undone = undoneIds(events);
  final sessions = <String, List<Json>>{};
  for (final event in events) {
    if (event['k'] != review || event['dev'] == own) continue;
    if (undone.contains(event['eid'])) continue;
    final at = (event['at']! as int) / 1000;
    if (at < since || at >= today.until) continue;
    final session = reviewSession(localDay(at).day, event['dev']! as String);
    (sessions[session] ??= []).add(event);
  }
  return {
    for (final id in [...sessions.keys]..sort(compareByCodePoint))
      if (_fill(sessions[id]!) case final filled when filled.isNotEmpty)
        id: filled,
  };
}

/// Reads the cards of each subject of [all] once.
ModuleOf moduleLookup(Curriculum all) {
  final seen = <String, Map<String, String>>{};
  Map<String, String> read(String subject) {
    try {
      return {
        for (final MapEntry(:key, :value)
            in all.subjects.cards(subject).entries)
          key: value.module,
      };
    } on Object catch (error) {
      all.warn('cards of $subject unreadable: $error');
      return const {};
    }
  }

  return (subject, card) {
    final module = (seen[subject] ??= read(subject))[card] ?? '';
    return module.isEmpty ? null : module;
  };
}

/// What the row of the review [event] says; null when its card is gone.
Taught? taughtBy(Json event, ModuleOf moduleOf) {
  final (subject, card) = (event['s'], event['c']);
  if (subject is! String || card is! String) return null;
  final module = moduleOf(subject, card);
  // Without a module the guard counts nothing, but it is still not time of the
  // tutor.
  return module != null || gatedSubjects.contains(subject)
      ? (subject: subject, module: module, activity: review)
      : null;
}

/// What the rows of [day] (`YYYYMMDD`) should say: those of [sessions], and
/// those of the drill, which end at the answer in [drills].
TagFor tagsFor(
  Map<String, List<FilledMinute>> sessions,
  Iterable<Json> drills,
  String day,
  ModuleOf moduleOf,
) {
  final wanted = {
    for (final MapEntry(key: id, value: filled) in sessions.entries)
      if (id.startsWith('review-$day-'))
        for (final (unit, event) in filled)
          entryIdFor(id, unit.block): (unit.endedAt, event),
  };
  final answered = {
    for (final event in drills)
      if (event['src'] == 'drill') event['at']: event,
  };
  return (entry, ended) {
    final event = entry.startsWith('drill-$day-')
        ? answered[(ended * 1000).truncate()]
        : switch (wanted[entry]) {
            (final at, final event) when at == ended => event,
            _ => null,
          };
    return event == null ? null : taughtBy(event, moduleOf);
  };
}

/// Pays each new minute of the reviews in the log of [all] through [credit],
/// and gives the receipts. What fails is logged, never thrown.
Future<List<Json>> payReviews(
  Curriculum all,
  UnitCredit credit, {
  double? now,
}) async {
  try {
    return await _payReviews(all, credit, now ?? all.clock() / 1000);
  } on Exception catch (error) {
    all.warn('app review credit skipped: $error');
    return [];
  }
}

Future<List<Json>> _payReviews(
  Curriculum all,
  UnitCredit credit,
  double now,
) async {
  final events = all.log.read();
  final sessions = filledMinutes(events, all.device, now);
  final moduleOf = moduleLookup(all);
  final written = <Json>[];
  for (final MapEntry(key: id, value: filled) in sessions.entries) {
    final reviews = {for (final (unit, event) in filled) unit.block: event};
    written.addAll(
      await credit.pay(
        [for (final (unit, _) in filled) unit],
        id,
        now: now,
        taughtOf: (unit) {
          final event = reviews[unit.block]!;
          final taught = taughtBy(event, moduleOf);
          if (taught == null) {
            all.warn(
              'app review: ${entryIdFor(id, unit.block)} has no module for '
              'card ${event['c']} of ${event['s']}',
            );
          }
          return taught;
        },
      ),
    );
  }
  final drills = events.where(
    (event) => event['k'] == review && event['dev'] == all.device,
  );
  final day = localDay(now).day.replaceAll('-', '');
  final tags = await addTags(
    credit.ledger,
    tagsFor(sessions, drills, day, moduleOf),
  );
  for (final row in [...written, ...tags]) {
    final error = row['error'];
    all.warn('app review: ${row['entry_id']} ${error ?? 'written'}');
  }
  return written;
}
