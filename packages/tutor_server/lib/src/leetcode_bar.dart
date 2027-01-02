/// What the bar shows in a theory lesson for LeetCode: the unit, how much of it
/// was taught, and the minutes that the guard counts.
///
/// Only to show it (`DOCS-contract-leetcode-bar.md`): nothing that pays or
/// refuses may read this. A number that the guard did not give, or that cannot
/// be a count, is left out and never 0; the app shows `?` for it.
library;

import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/guard_route.dart';
import 'package:tutor_server/src/ledger_pay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_credit.dart';

const _maxCount = 10000;

int? _count(Object? value, {int least = 0}) =>
    value is int && value >= least && value <= _maxCount ? value : null;

/// Makes the map of the bar.
class LeetcodeBar {
  /// From the cards of [all], the ledger of [credit] and the word of [guard].
  const new(this.all, this.credit, this.guard);

  /// All subjects.
  final Curriculum all;

  /// Has the ledger.
  final UnitCredit credit;

  /// Has the minutes.
  final GuardRoute guard;

  /// The map for [card] of [subject] at [at]; null when the guard does not let
  /// it be taught now, and then the guard is not asked.
  Future<Json?> of(String subject, String card, double at) async {
    if (!gatedSubjects.contains(subject)) return null;
    final grant = all.phase.read();
    final cards = all.subjects.cards(subject);
    final module = cards[card]?.module;
    if (grant == null || module == null) return null;
    if (!grant.modules.contains((subject, module))) return null;
    final live = [
      for (final MapEntry(key: id, value: one) in cards.entries)
        if (one.module == module && !one.isSuspended) id,
    ];
    final taught = all.fold().pcTaughtIds(subject);
    final paid = credit.paidOn(at, const {guardCreditKind});
    return {
      'unit': grant.unit,
      'taught': live.where(taught.contains).length,
      'total': live.length,
      'full': paid >= dailyCapMinutes,
      ..._numbers(await guard.theory(), grant.unit, at),
    };
  }

  /// What [said] of the guard is worth for [unit] today.
  Json _numbers(Json? said, String unit, double at) {
    if (said == null ||
        said['checked'] != true ||
        said['phase'] != 'theory' ||
        said['day'] != localDay(at).day ||
        (said['unit'] ?? unit) != unit) {
      return const {};
    }
    final needed = _count(said['minutes_per_credit'], least: 1);
    final into = _count(said['minutes_into_credit']);
    // A credit is earned at that many minutes: more is no reading.
    final isOver = into != null && needed != null && into > needed;
    return {
      'into': ?(isOver ? null : into),
      'per_credit': ?needed,
      'credits': ?_count(said['credits_today']),
      'needed': ?_count(said['needed']),
    };
  }
}
