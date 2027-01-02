/// The cards of a LeetCode module, written for the problems that it prepares
/// for, and the report on which card covers which problem.
///
/// Each problem belongs to a family, and each family has a card. A first draft
/// that leaves problems out gets one more question for them. A card that no
/// family names goes, unless too few would be left.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/draft_prompt.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// So many cards must be left when others go.
const fewestKept = 4;

/// The host in the source of a card that a post-mortem added.
const postmortemHost = 'postmortem.leetcode-coach.invalid';

/// What a draft gave: the cards and the report.
typedef GatedDraft = ({List<Object?> cards, Json report});

List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];

Set<String> _named(Object? families) => {
  for (final family in _list(families).whereType<Json>())
    for (final id in _list(family['cards'])) pythonStrOf(id),
};

List<String> _texts(Object? values) => [
  for (final one in _list(values)) pythonStrOf(one),
];

/// Writes cards for the question [text] and the [problems] of the module.
Future<GatedDraft> draftForProblems(
  AskModel model,
  List<Json> problems,
  String text,
) async {
  final rules = draftRules(gatedMost);
  final ask = '$text\n\n${gatedRules(problems)}';
  final first = await model(rules, ask, gatedForm);
  var cards = [..._list(first['cards']).take(gatedMost)];
  final families = [..._list(first['families'])];
  var uncovered = _texts(first['uncovered']);
  final room = gatedMost - cards.length;
  final isToppedUp = uncovered.isNotEmpty && room > 0 && problems.isNotEmpty;
  if (isToppedUp) {
    final known = {
      for (final card in cards.whereType<Json>())
        pythonStrOf(card['id']): card['front'],
    };
    final more = await model(
      rules,
      '$ask\n\nCards already drafted (id: front): ${pythonJsonEncode(known)}\n'
      'Draft at most $room more card(s), ONLY for these uncovered problems: '
      '${uncovered.join(', ')}. Report their families.',
      gatedForm,
    );
    cards.addAll(_list(more['cards']).take(room));
    families.addAll(_list(more['families']));
    uncovered = _texts(more['uncovered']);
  }
  final named = _named(families);
  final orphans = [
    if (problems.isNotEmpty)
      for (final card in cards.whereType<Json>())
        if (pythonTruthOf(card['id']))
          if (pythonStrOf(card['id']) case final id when !named.contains(id))
            id,
  ];
  final areDropped =
      orphans.isNotEmpty && cards.length - orphans.length >= fewestKept;
  if (areDropped) {
    cards = [
      for (final card in cards)
        if (card is! Json || !orphans.contains(card['id'])) card,
    ];
  }
  return (
    cards: cards,
    report: <String, Object?>{
      'problems': [for (final one in problems) one['slug']],
      'families': families,
      'uncovered': uncovered,
      'twins': _list(first['twins']),
      'orphans_dropped': areDropped ? orphans : <String>[],
      'orphans_kept': areDropped ? <String>[] : orphans,
      'topped_up': isToppedUp,
      'drafted': cards.length,
      'cap': gatedMost,
    },
  );
}

/// The live cards of [module] that no family of [report] names.
///
/// Those of [keep] and of a post-mortem stay. None goes without a problem list,
/// or when too few would be left.
List<String> staleCards(
  Map<String, CardRecord> cards,
  String module,
  Json report,
  Set<String> keep,
) {
  if (!pythonTruthOf(report['problems'])) return [];
  final stay = {..._named(report['families']), ...keep};
  final live = [
    for (final MapEntry(key: id, value: card) in cards.entries)
      if (card.module == module && !card.isSuspended) id,
  ];
  final gone = [
    for (final id in live)
      if (!stay.contains(id) && !cards[id]!.source.contains(postmortemHost)) id,
  ]..sort(compareByCodePoint);
  return live.length - gone.length >= fewestKept ? gone : [];
}

/// The reports of the subjects, `coverage.json`.
class CoverageReports {
  /// In the folders of [subjects].
  const new(this.subjects);

  /// The subjects.
  final SubjectStore subjects;

  File _file(String subject) =>
      File('${subjects.folder(subject).path}/coverage.json');

  Json _read(String subject) {
    final file = _file(subject);
    try {
      return switch (readJson(file)) {
        final Json found => found,
        _ => {},
      };
    } on FormatException catch (error) {
      subjects.warn('coverage file ${file.path} unreadable: ${error.message}');
    } on FileSystemException catch (error) {
      subjects.warn('coverage file ${file.path} unreadable: $error');
    }
    return {};
  }

  /// The report of [module]; empty without one.
  Json of(String subject, String module) => switch (_read(subject)[module]) {
    final Json report => report,
    _ => {},
  };

  /// Keeps the [report] of [module] with the ids of the cards that passed.
  void save(String subject, String module, Json report, List<String> kept) {
    final all = {
      ..._read(subject),
      module: {...report, 'kept': kept},
    };
    _file(subject)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(pythonJsonEncode(all, ascii: false, indent: 1));
  }

  /// Adds the cards [gone] to the report of [module].
  void addStale(String subject, String module, List<String> gone) {
    final report = of(subject, module);
    if (report.isEmpty) return;
    save(subject, module, {
      ...report,
      'stale_suspended': [..._list(report['stale_suspended']), ...gone],
    }, _texts(report['kept']));
  }

  /// The reports as text, of each module or of [module] alone.
  List<String> lines(String subject, [String? module]) {
    if (!_file(subject).existsSync()) {
      return ['no coverage report for $subject yet'];
    }
    final lines = [
      for (final MapEntry(key: id, value: report) in _read(subject).entries)
        if (module == null || module.isEmpty || id == module)
          ..._shown(id, report! as Json),
    ];
    return lines.isEmpty
        ? ['no coverage report for $subject ${module ?? 'None'}']
        : lines;
  }

  static List<String> _shown(String module, Json report) {
    String listed(Object? values) => _texts(values).join(', ');
    String orNone(String text) => text.isEmpty ? '(none)' : text;
    final twins = [
      for (final twin in _list(report['twins']).whereType<Json>())
        '${pythonStrOf(twin['keep'])} / hold ${pythonStrOf(twin['hold'])}',
    ].join('; ');
    final orphans = listed(report['orphans_dropped']);
    final stale = listed(report['stale_suspended']);
    final (kept, problems) = (
      _list(report['kept']).length,
      _list(report['problems']).length,
    );
    final cap = pythonStrOf(report['cap']);
    final lines = [
      '$module: $kept drafted card(s) kept (cap $cap), $problems problem(s)',
    ];
    for (final family in _list(report['families']).whereType<Json>()) {
      final slugs = listed(family['slugs']);
      lines.add(
        '  family ${pythonStrOf(family['name'])}: $slugs -> '
        '${listed(family['cards'])}',
      );
    }
    return [
      ...lines,
      '  uncovered: ${orNone(listed(report['uncovered']))}',
      '  twins: ${orNone(twins)}',
      if (orphans.isNotEmpty) '  orphans dropped: $orphans',
      if (stale.isNotEmpty) '  earlier cards suspended (no problem): $stale',
    ];
  }
}

/// How many live cards [module] has.
int liveCards(Iterable<CardRecord> cards, String module) =>
    cards.where((card) => card.module == module && !card.isSuspended).length;

/// Suspends the cards of [module] that no family names, now; gives their ids.
List<String> pruneCards(Curriculum all, String subject, String module) {
  final subjects = all.subjects;
  final reports = CoverageReports(subjects);
  final taught = all.fold().taughtIds(subject);
  final meta = subjects.needMeta(subject);
  final plan = subjects.plan(subject);
  final current = plan?.module(module);
  final cards = subjects.cards(subject);
  final gone = staleCards(cards, module, reports.of(subject, module), taught);
  if (gone.isEmpty || current == null) return [];
  for (final id in gone) {
    cards[id]!.isSuspended = true;
  }
  current.cards = liveCards(cards.values, module);
  subjects.commit(subject, meta, Change(plan: plan, cards: cards));
  reports.addStale(subject, module, gone);
  subjects.warn('coverage prune $subject/$module suspended ${reprOf(gone)}');
  return gone;
}
