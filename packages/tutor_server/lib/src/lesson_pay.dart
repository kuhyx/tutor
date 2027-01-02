/// Pays the minutes of lessons, and knows the total of the day.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backfill.dart';
import 'package:tutor_server/src/card_source.dart' show CardSource;
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/live_lesson.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session_history.dart' show defaultSubject;
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/transcript_start.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// Writes the rows of lessons and logs their receipts.
class LessonPay {
  /// Into [credit]; [sourceOf] finds the cards of a subject, or throws.
  new(
    this.store,
    this.credit,
    this.clock, {
    required this.sourceOf,
    required this.warn,
  });

  /// Has the transcripts.
  final Store store;

  /// Writes the rows.
  final UnitCredit credit;

  /// The time.
  final LessonClock clock;

  /// The cards of a subject.
  final CardSource Function(String subject) sourceOf;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  (String, int) _seen = ('', 0);

  String get _day => localDay(clock.time).day;

  /// The total of today, as the newest row saw it; 0 after midnight.
  int get minutesToday => _seen.$1 == _day ? _seen.$2 : 0;

  /// The total of today is [minutes] or more.
  void sawToday(int minutes) => _seen = (_day, max(minutesToday, minutes));

  /// Pays [units] of the [lesson] that runs.
  Future<void> record(LiveLesson lesson, List<BlockReady> units) async {
    if (units.isEmpty) return;
    final (:session, :talk, :card, :source) = lesson;
    final rows = await credit.payLesson(
      units,
      talk.sessionId,
      now: clock.time,
      subject: source.subject,
      module: card.topic.stem,
    );
    for (final row in rows) {
      if (pythonTruthOf(row['recorded'])) {
        sawToday(row['minutes_today']! as int);
      }
      talk.receipts.add(row);
      store.log(talk.sessionId, {'type': 'credit', ...row});
    }
  }

  /// Pays [units] of a session that is not live: its transcript says what it
  /// taught, never the card on the screen.
  Future<List<Json>> _payOther(List<BlockReady> units, String session) {
    final start = transcriptStart(store.transcript(session), warn: warn);
    final subject = switch (start['subject']) {
      final String subject => subject,
      _ => defaultSubject,
    };
    DeckCard? card;
    void gone(Object why) =>
        warn('backfill $session: no card of $subject: $why');
    try {
      card = sourceOf(subject)
          .cards()
          .where((one) => one.id == start['card'])
          .firstOrNull;
    } on RequestError catch (error) {
      gone(error);
    } on FormatException catch (error) {
      gone(error);
    } on IOException catch (error) {
      gone(error);
    }
    return credit.payLesson(
      units,
      session,
      now: clock.time,
      subject: subject,
      module: card?.topic.stem,
    );
  }

  /// Pays what the transcripts of today earned and no row pays.
  Future<void> payToday() async =>
      sawToday(await payDay(store, clock.today, _payOther, warn: warn));

  /// Pays [session], taught on the phone, on any day. False when a write
  /// failed: then it has to run again. A full day is no failure.
  Future<bool> payPhone(String session) async {
    final replay = SessionReplay.of(store.transcript(session), warn: warn);
    final rows = replay == null
        ? const <Json>[]
        : await _payOther(replay.units, session);
    for (final row in rows) {
      store.log(session, {'type': 'credit', ...row});
      if (session.startsWith(clock.today) && pythonTruthOf(row['recorded'])) {
        sawToday(row['minutes_today']! as int);
      }
    }
    return rows.every(
      (row) => pythonTruthOf(row['recorded']) || row['error'] == dailyCapError,
    );
  }
}
