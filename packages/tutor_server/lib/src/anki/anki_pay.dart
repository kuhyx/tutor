/// Pays Anki reviews that were done while Claude was away, as tutor minutes.
///
/// A review counts when its time is in an [Outage]. Each full minute of such
/// reviews on one day pays one minute, which ended at the review that filled
/// it. Every pass counts the whole day again and writes only what is new.
library;

import 'package:tutor_server/src/anki/collection.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// The session under which the Anki minutes of [day] are paid.
String ankiSession(String day) => 'anki-$day';

/// One unit for each full minute of [reviews], which are of one day, that were
/// done while one of [outages] lasted.
List<BlockReady> ankiUnits(Iterable<AnkiReview> reviews, List<Outage> outages) {
  final units = <BlockReady>[];
  var total = 0;
  for (final review in reviews) {
    final at = review.id / 1000;
    if (!outages.any((one) => one.covers(at))) continue;
    if (review.spentMs > 0) total += review.spentMs;
    while (total >= (units.length + 1) * 60000) {
      units.add((
        block: units.length + 1,
        activeSeconds: total / 1000,
        endedAt: at,
        checksPassed: 0,
        checksTotal: 0,
      ));
    }
  }
  return units;
}

/// Pays the reviews of today and of yesterday.
class AnkiPay {
  /// Reads [collection] and [outages], and pays with [credit].
  new(this.collection, {required this.outages, required this.credit});

  /// Where the reviews are.
  final AnkiCollection collection;

  /// When Claude was away.
  final OutageLog outages;

  /// Writes the rows.
  final UnitCredit credit;

  /// Two passes at once could read different totals and pay a minute twice.
  final _queue = OneByOne();

  /// Pays each new minute, and gives the minutes of today that count.
  ///
  /// Throws an [AnkiError].
  Future<int> pay(double now) => _queue.run(() => _pay(now));

  Future<int> _pay(double now) async {
    final today = localDay(now);
    // A review at 23:50 that came at 00:10 still pays yesterday.
    final since = localDay(today.from - 1).from;
    final days = <String, List<AnkiReview>>{};
    for (final review in await collection.reviews(since)) {
      days.putIfAbsent(localDay(review.id / 1000).day, () => []).add(review);
    }
    final away = outages.all();
    var counted = 0;
    for (final day in days.keys.toList()..sort()) {
      final units = ankiUnits(days[day]!, away);
      if (day == today.day) counted = units.length;
      for (final row in await credit.pay(units, ankiSession(day), now: now)) {
        final result = row['recorded'] == true ? 'ok' : row['error'];
        collection.warn(
          'anki: ${row['entry_id']} paid ${row['minutes']} min ($result)',
        );
      }
    }
    return counted;
  }

  /// [pay] for a pass that nobody waits for: a collection that is missing or
  /// broken only goes into the log.
  Future<void> payQuietly(double now) async {
    try {
      await pay(now);
    } on AnkiError catch (error) {
      collection.warn('no credit for Anki: $error');
    }
  }

  /// Pays, and then says how today stands. Without a collection that is zero.
  ///
  /// Throws an [AnkiError] when there is one that cannot be read.
  Future<Json> status(double now) async {
    final counted = collection.file.existsSync() ? await pay(now) : 0;
    final outage = outages.current(now);
    final session = ankiSession(localDay(now).day);
    return {
      'credited_today_min': credit.ledger.sessionMinutes(session).length,
      'eligible_today_min': counted,
      'last_sync_at': collection.lastSync,
      'unavailable': outage == null
          ? null
          : {'until': outage.end, 'reason': outage.reason},
    };
  }
}
