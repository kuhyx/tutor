/// The numbers of the page: what he earned, what he learned and what the gate
/// will ask. Its text is the `stats` node of DOCS-contract-stats.md.
library;

import 'dart:io';
import 'dart:math';

import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/carry.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/forecast.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/own_minutes.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

/// The whole minutes that he was busy in the [sessions] that began on [day]. A
/// new card is a new session, whose own clock begins at 0.
int activeMinutes(
  Directory sessions,
  String day, {
  required void Function(String) warn,
}) {
  var seconds = 0.0;
  for (final file in transcriptsIn(sessions, day.replaceAll('-', ''))) {
    final name = file.uri.pathSegments.last.replaceFirst('.jsonl', '');
    if (!isSessionId(name)) continue;
    final talk = SessionReplay.of(file, warn: warn)?.conversation;
    seconds += talk?.clock.activeSeconds ?? 0;
  }
  return seconds ~/ 60;
}

Map<String, int> _countByDay(Iterable<int> times) {
  final days = <String, int>{};
  for (final at in times) {
    days.update('${dayAt(at / 1000)}', (many) => many + 1, ifAbsent: () => 1);
  }
  return days;
}

/// The numbers of now. [minutes] of each day is from [ledger] if it is null.
Json statsOf(Curriculum all, CreditLedger ledger, [Map<String, int>? minutes]) {
  final root = all.state.root;
  final perDay = minutes ?? minutesByDay(ledger);
  final fold = all.fold();
  final now = all.clock() / 1000;
  final today = dayAt(now);
  final taught = _countByDay(fold.cards.values.expand((card) => card.newAt));
  final reviews = _countByDay([
    for (final event in fold.kept)
      if (event['k'] == 'review') event['at']! as int,
  ]);
  final paid = PaidDays.of(ledger.paid());
  final bank = paid.bankOn(today);
  final own = ownMinutes(ledger, now);
  final target = ledger.targetMinutes(now);
  final outage = OutageLog(root, warn: all.warn).current(now);
  final days = {...perDay.keys, ...taught.keys, ...reviews.keys}.toList()
    ..sort();
  return {
    'today': {
      'day': '$today',
      'credited_minutes': min(perDay['$today'] ?? 0, target),
      'active_minutes': activeMinutes(
        Directory('${root.path}/sessions'),
        '$today',
        warn: all.warn,
      ),
      'target': target,
      'new': taught['$today'] ?? 0,
      'banked': bank.banked,
      'prepaid': bank.prepaid,
      // With it, Start takes the drill before it sends.
      'unavailable': outage == null
          ? null
          : {'until': outage.end, 'reason': outage.reason},
      'own_minutes': own.own,
      'lc_minutes': own.leetcode,
    },
    'days': {
      for (final day in days)
        day: {
          'minutes': perDay[day] ?? 0,
          'taught': taught[day] ?? 0,
          'reviews': reviews[day] ?? 0,
        },
    },
    'forecast': Forecast.of(paid, today, monthDays(today)).toJson(),
  };
}
