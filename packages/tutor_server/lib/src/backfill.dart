/// Pays the minutes of a day that its transcripts earned and no row pays.
///
/// A restart may come between a minute and its row. Each transcript of the day
/// runs through the clock again, and the ledger says what is paid, so a second
/// run pays nothing.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';

/// Gives each transcript of [day] (`YYYYMMDD`) in [store] to [pay], the oldest
/// first, and logs the receipts there. The cap of the day ends it.
///
/// Gives the newest total of the day that a row saw; 0 when none was written.
Future<int> payDay(
  Store store,
  String day,
  Future<List<Json>> Function(List<BlockReady> units, String session) pay, {
  required void Function(String) warn,
}) async {
  var today = 0;
  for (final file in transcriptsIn(store.sessions, '$day-')) {
    final replay = SessionReplay.of(file, warn: warn);
    if (replay == null || replay.units.isEmpty) continue;
    final session = replay.conversation.sessionId;
    for (final row in await pay(replay.units, session)) {
      store.log(session, {'type': 'credit', ...row});
      if (pythonTruthOf(row['recorded'])) {
        final seen = row['minutes_today']! as int;
        if (seen > today) today = seen;
      } else if (row['error'] == dailyCapError) {
        return today;
      }
    }
  }
  return today;
}
