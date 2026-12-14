// Home's order (kuhy, 2026-12-14): subjects closest to every card having
// had its tutor session first; done = taught, not recalled; modules not
// drafted yet count as the subject's mean drafted module.
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/model/card.dart';
import 'package:tutor/model/plan.dart';
import 'package:tutor/model/subject.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/progress/session_work.dart';

StudyCard _card(String module, {bool suspended = false}) => StudyCard(
  module: module,
  order: 1,
  front: 'F',
  back: 'B',
  source: 'https://x',
  excerpt: 'e',
  rev: 1,
  origin: 'seed',
  suspended: suspended,
);

SubjectData _subject(List<String> modules, Map<String, StudyCard> cards) =>
    SubjectData(
      id: 's',
      meta: const SubjectMeta(
        title: 'S',
        goal: '',
        status: SubjectStatus.active,
        created: 1,
        planRev: 1,
        rev: 1,
        origin: 'seed',
      ),
      plan: Plan(
        rev: 1,
        status: 'approved',
        modules: [for (final m in modules) Module(id: m, title: m)],
      ),
      cards: cards,
    );

void main() {
  test('every module drafted: the drafted cards, exact', () {
    final s = _subject(['a'], {'a1': _card('a'), 'a2': _card('a')});
    final w = sessionWork(s, const Tally(cards: 2, taught: 1, mastered: 1));
    expect((w.done, w.total, w.estimated, w.left), (1, 2, false, 1));
    expect(w.share, 0.5);
    expect(w.text, '1/2');
    expect(w.label, '1 of 2 cards done in a session');
  });

  test('a module not drafted counts as the mean drafted module', () {
    // a: 3 cards, b: 2 (+1 suspended, still drafted), c and d: none yet.
    final s = _subject(
      ['a', 'b', 'c', 'd'],
      {
        'a1': _card('a'),
        'a2': _card('a'),
        'a3': _card('a'),
        'b1': _card('b'),
        'b2': _card('b'),
        'b3': _card('b', suspended: true),
      },
    );
    final w = sessionWork(s, const Tally(cards: 5, taught: 4));
    // round(5 / 2) = 3 per missing module.
    expect((w.done, w.total, w.estimated), (4, 11, true));
    expect(w.text, '4/~11');
    expect(w.label, '4 of about 11 cards done in a session');
  });

  test('nothing drafted: kCardsPerModule a module; no plan: nothing', () {
    final w = sessionWork(_subject(['a', 'b'], const {}), const Tally());
    expect((w.done, w.total, w.estimated), (0, 2 * kCardsPerModule, true));
    expect(w.share, 0);
    final none = SubjectData(id: 'n', meta: _subject([], const {}).meta);
    final n = sessionWork(none, const Tally());
    expect((n.total, n.estimated, n.share), (0, false, 0.0));
  });

  test('order: fewest left, then larger share, then title; unknown last', () {
    const near = SessionWork(done: 118, total: 121);
    const small = SessionWork(done: 0, total: 7);
    const half = SessionWork(done: 7, total: 14);
    const big = SessionWork(done: 0, total: 719, estimated: true);
    final pairs = <(SessionWork?, String)>[
      (null, 'Drafting'),
      (big, 'Untouched'),
      (const SessionWork(done: 0, total: 0), 'Empty'),
      (small, 'Small'),
      (half, 'Half'),
      (near, 'Near'),
      (near, 'Also near'),
      (null, 'Another draft'),
    ]..sort(byWorkLeft);
    expect(pairs.map((p) => p.$2), [
      'Also near',
      'Near',
      'Half', // 7 left, half done, before Small: 7 left, none done
      'Small',
      'Untouched',
      'Another draft',
      'Drafting',
      'Empty',
    ]);
  });
}
