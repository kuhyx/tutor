/// `stats` (curriculum §7, worker-written) and `feedback/{fid}` (§6).
library;

import 'package:tutor/model/json.dart';
import 'package:tutor/model/outage_window.dart';
import 'package:tutor/model/unlock_forecast.dart';

/// `stats.today`: the header counters.
class Today {
  /// Creates the record.
  const new({
    required this.day,
    required this.creditedMinutes,
    required this.target,
    required this.newCards,
    this.activeMinutes,
    this.banked,
    this.prepaid,
    this.ownMinutes = 0,
    this.lcMinutes = 0,
    this.unavailable,
  });

  /// Parses `stats.today`.
  factory fromJson(Json j) => Today(
    day: str(j, 'day'),
    creditedMinutes: integer(j, 'credited_minutes'),
    activeMinutes: intOr(j, 'active_minutes'),
    target: integer(j, 'target'),
    newCards: integer(j, 'new'),
    banked: intOr(j, 'banked'),
    prepaid: intOr(j, 'prepaid'),
    ownMinutes: intOr(j, 'own_minutes') ?? 0,
    lcMinutes: intOr(j, 'lc_minutes') ?? 0,
    unavailable: switch (objOr(j, 'unavailable')) {
      final u? => OutageWindow.fromJson(u),
      null => null,
    },
  );

  /// PC-local date `YYYY-MM-DD`.
  final String day;

  /// Verified minutes today.
  final int creditedMinutes;

  /// Engaged minutes of today's sessions (null: an older worker).
  final int? activeMinutes;

  /// Daily target (60).
  final int target;

  /// Cards taught today.
  final int newCards;

  /// Carry-over bank balance after today (DOCS-contract-carry.md; null: an
  /// older worker).
  final int? banked;

  /// Banked minutes counted today (null: an older worker).
  final int? prepaid;

  /// kuhy's own verified minutes today, carry rows left out (0: an older
  /// worker; DOCS-contract-carry.md "Stats").
  final int ownMinutes;

  /// Today's LeetCode-theory minutes (leetcode-guard pays them; 0: none or
  /// an older worker).
  final int lcMinutes;

  /// The outage window as the worker last published it; read it through
  /// [outageAt], which clears a past one.
  final OutageWindow? unavailable;

  /// [unavailable] while still open at [now], else null.
  OutageWindow? outageAt(DateTime now) =>
      (unavailable?.openAt(now) ?? false) ? unavailable : null;

  /// Wire form.
  Json toJson() => {
    'day': day,
    'credited_minutes': creditedMinutes,
    'active_minutes': ?activeMinutes,
    'target': target,
    'new': newCards,
    'banked': ?banked,
    'prepaid': ?prepaid,
    'own_minutes': ownMinutes,
    'lc_minutes': lcMinutes,
    'unavailable': ?unavailable?.toJson(),
  };
}

/// One `stats.days` entry.
class DayStats {
  /// Creates the record.
  const new({
    required this.minutes,
    required this.taught,
    required this.reviews,
  });

  /// Parses a day.
  factory fromJson(Object? v) {
    final j = asJson(v, 'day');
    return DayStats(
      minutes: intOr(j, 'minutes') ?? 0,
      taught: intOr(j, 'taught') ?? 0,
      reviews: intOr(j, 'reviews') ?? 0,
    );
  }

  /// Credited minutes.
  final int minutes;

  /// Cards taught.
  final int taught;

  /// Reviews done.
  final int reviews;

  /// Wire form.
  Json toJson() => {'minutes': minutes, 'taught': taught, 'reviews': reviews};
}

/// `stats`.
class Stats {
  /// Creates the record.
  const new({required this.today, required this.days, this.forecast});

  /// Parses `stats`.
  factory fromJson(Json j) => Stats(
    today: Today.fromJson(asJson(j['today'], 'today')),
    days: mapOf(j, 'days', DayStats.fromJson),
    forecast: switch (objOr(j, 'forecast')) {
      final f? => UnlockInputs.fromJson(f),
      null => null,
    },
  );

  /// Today's counters.
  final Today today;

  /// Per-day timeline keyed by date.
  final Map<String, DayStats> days;

  /// The unlock forecast's inputs (null: an older worker).
  final UnlockInputs? forecast;

  /// Wire form.
  Json toJson() => {
    'today': today.toJson(),
    'days': {for (final e in days.entries) e.key: e.value.toJson()},
    'forecast': ?forecast?.toJson(),
  };
}

/// Feedback category.
enum FeedbackCategory {
  /// Layout or control problem.
  ui,

  /// Tutor answer problem.
  response,

  /// The learning experience.
  experience,

  /// Anything else.
  other,
}

/// `feedback/{fid}`: a developer report; never reaches the model.
class Feedback {
  /// Creates the record.
  const new({
    required this.text,
    required this.dev,
    required this.at,
    required this.route,
    this.category,
    this.session,
    this.msg,
    this.files = const [],
  });

  /// Parses a report.
  factory fromJson(Json j) => Feedback(
    category: j['category'] == null
        ? null
        : byWire(FeedbackCategory.values, str(j, 'category'), (c) => c.name),
    text: strOr(j, 'text') ?? '',
    dev: str(j, 'dev'),
    at: integer(j, 'at'),
    route: str(j, 'route'),
    session: strOr(j, 'session'),
    msg: strOr(j, 'msg'),
    files: listOf(j, 'files', (f) => asJson(f, 'files')),
  );

  /// Maximum [text] length.
  static const maxText = 4000;

  /// Category: old reports only; the dialog no longer asks (2026-12-19).
  final FeedbackCategory? category;

  /// Report text (<= [maxText]).
  final String text;

  /// Reporting device.
  final String dev;

  /// Device time (ms).
  final int at;

  /// Screen it was filed from.
  final String route;

  /// Session it concerns.
  final String? session;

  /// Message key it concerns.
  final String? msg;

  /// Attachments: `{"upload","chunks","sha256","mime","name"}` each, the
  /// bytes waiting in `uploads/{upload}` (DOCS-contract-session.md).
  final List<Json> files;

  /// Wire form.
  Json toJson() => compact({
    'category': category?.name,
    'text': text,
    'files': files.isEmpty ? null : files,
    'session': session,
    'msg': msg,
    'dev': dev,
    'at': at,
    'route': route,
  });
}
