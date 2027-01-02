/// The sessions of the modes without a model, the drill and the reading, and
/// what they pay.
///
/// A mode has one session for each local day, and a new one after a restart.
/// From the question to the answer the time counts as that of a reply, whatever
/// the answer is. It logs to a folder of its own: the history shows only
/// `sessions`.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// Faster is a guess and earns nothing.
const double leastPickSeconds = 3;

/// The clock asks whether a typed reply is filler; a pick never is.
const _pick = 'multiple-choice pick';

/// One session of a mode, on one day.
class QuizRun {
  /// The session [id] on [day].
  new(this.id, this.day);

  /// Its id.
  final String id;

  /// Its local day.
  final String day;

  /// Counts the time that earns.
  final clock = EngagementClock();
}

String _two(int number) => '$number'.padLeft(2, '0');

/// The sessions of one mode.
class QuizRuns {
  /// Of the mode [name], `drill` or `read`, in the data folder [root].
  new(Directory root, this.name, this.credit, {Random? random})
    : folder = Directory('${root.path}/$name'),
      _random = random ?? Random.secure();

  /// Where they log.
  final Directory folder;

  /// The mode.
  final String name;

  /// Pays them.
  final UnitCredit credit;

  final Random _random;

  /// The one that runs; none before the first question.
  QuizRun? current;

  /// The session of the day of [at]; a new one on a new day.
  QuizRun runAt(double at) {
    final day = localDay(at).day;
    if (current case final run? when run.day == day) return run;
    final time = DateTime.fromMillisecondsSinceEpoch((at * 1000).floor());
    final clock = [time.hour, time.minute, time.second].map(_two).join();
    final mark = _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
    final id = '$name-${day.replaceAll('-', '')}-$clock-$mark';
    return current = QuizRun(id, day);
  }

  /// What the page shows: the active minutes of this session and all that was
  /// paid on the day of [at].
  Json today(double at) {
    final run = current;
    final isToday = run != null && run.day == localDay(at).day;
    return {
      'active_min': isToday ? run.clock.activeSeconds ~/ 60 : 0,
      'credited_min': credit.paidOn(at),
    };
  }

  /// Adds [event] to the log of [run].
  void log(QuizRun run, Json event) {
    folder.createSync(recursive: true);
    final now = DateTime.now().microsecondsSinceEpoch / 1000000;
    final line = pythonJsonEncode({'logged_at': now, ...event}, ascii: false);
    File('${folder.path}/${run.id}.jsonl')
        .writeAsStringSync('$line\n', mode: .append);
  }

  /// Counts the time from [shown] to the answer [at] and pays the minutes that
  /// it filled, for what was [taught]. Gives their receipts.
  Future<List<Json>> accrue(
    QuizRun run, {
    required double shown,
    required double at,
    required Taught taught,
  }) async {
    run.clock
      ..tutorMessage(shown)
      ..userReply(at, _pick, isLowEffort: at - shown < leastPickSeconds)
      // Nothing counts from the answer to the next question.
      ..tutorMessage(at);
    final units = run.clock.readyBlocks();
    if (units.isEmpty) return const [];
    final rows = await credit.pay(
      units,
      run.id,
      now: at,
      subject: taught.subject,
      taughtOf: (_) => taught,
    );
    for (final row in rows) {
      log(run, {'type': 'credit', ...row});
    }
    return rows;
  }
}

/// Whether one of the receipts [rows] paid a minute.
bool isPaid(List<Json> rows) => rows.any(
  (row) => pythonTruthOf(row['recorded']) && pythonTruthOf(row['minutes']),
);
