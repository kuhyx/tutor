/// An analysis as text for a terminal.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show roundHalfEven;
import 'package:tutor_server/src/postmortem/analysis.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/store.dart';

const _short = {
  'Wrong Answer': 'WA',
  'Compile Error': 'CE',
  'Time Limit Exceeded': 'TLE',
  'Runtime Error': 'RE',
  'Output Limit Exceeded': 'OLE',
  'Memory Limit Exceeded': 'MLE',
};

String _share(Object? pair) => switch (pair) {
  [final int done, final int all] when all != 0 =>
    '$done/$all (${roundHalfEven(100 * done / all)}%)',
  [final int done, final int all] => '$done/$all',
  _ => throw FormatException('no share: $pair'),
};

String _minutes(Json row) =>
    '${row['estimated'] == true ? '~' : ''}${row['minutes'] ?? '?'}';

String _mark(Json row) => switch (row) {
  {'reuse_of': final String slug} when slug.isNotEmpty => 'reuse of $slug',
  {'one_shot': true} => 'one-shot',
  _ => 'missed',
};

List<String> _problem(Json row) {
  final (used, skipped) = (row['used']! as List, row['skipped']! as List);
  final head =
      '${row['slug']}: ${row['phase']}-theory, ${row['tries']} tries, '
      '${_minutes(row)} min, hints ${row['hints']}, ${_mark(row)}';
  return [
    '  $head',
    if (used.isNotEmpty || skipped.isNotEmpty)
      '    used ${pythonStrOf(used)} skipped ${pythonStrOf(skipped)}',
    for (final name in const ['instead', 'finding'])
      if (row[name] != '') '    $name: ${row[name]}',
  ];
}

List<String> _card(Json row) => [
  '  [${row['change']}] ${row['id']}: ${row['front']}',
  if (row['new_front'] != '' || row['new_back'] != '')
    '    -> Q: ${row['new_front']} A: ${row['new_back']}',
  if (row['used_by'] case final List<Object?> slugs when slugs.isNotEmpty)
    '    used by one-shot: ${slugs.join(', ')}',
  if (row['finding'] != '') '    ${row['finding']}',
];

/// The whole [analysis].
String analysisText(Json analysis) {
  final shares = analysis['one_shot']! as Json;
  final (after, before) = (_share(shares['post']), _share(shares['pre']));
  final problems = objectsIn(analysis['problems']);
  final news = objectsIn(analysis['new_cards']);
  final lessons = analysis['lessons']! as Json;
  final (fix, keep) = (objectsIn(lessons['fix']), objectsIn(lessons['keep']));
  final later = [
    for (final one in objectsIn(analysis['future'])) ...objectsIn(one['cards']),
  ];
  return [
    'post-mortem ${analysis['unit']} (${analysis['subject']})',
    'one-shot post-theory $after; pre-theory $before',
    'problems (${problems.length}):',
    ...problems.expand(_problem),
    'cards:',
    ...objectsIn(analysis['cards']).expand(_card),
    'new cards (${news.length}):',
    for (final one in news) '  + Q: ${one['front']} A: ${one['back']}',
    'lessons: ${fix.length} fix, ${keep.length} keep',
    for (final one in fix) '  fix: ${one['pattern']}',
    for (final one in keep) '  keep: ${one['card']}: ${one['opening']}',
    'future modules: ${later.length} proposed cards',
  ].join('\n');
}

List<String> _failures(Solve solve) => [
  ...(solve.row['failed']! as List<Object?>).cast<String>(),
];

/// `3 failed (2 Wrong Answer, 1 Runtime Error)`, the most frequent first.
String failureTotals(List<String> failed) {
  final counts = <String, int>{};
  for (final one in failed) {
    counts.update(one, (count) => count + 1, ifAbsent: () => 1);
  }
  final places = [...counts.keys];
  final parts = [...counts.entries]
    ..sort((a, b) {
      final order = b.value - a.value;
      if (order != 0) return order;
      return places.indexOf(a.key) - places.indexOf(b.key);
    });
  final listed = parts.map((one) => '${one.value} ${one.key}').join(', ');
  return '${failed.length} failed${listed.isEmpty ? '' : ' ($listed)'}';
}

String _measuredLine(Solve solve) {
  final row = solve.row;
  final failed = [for (final one in _failures(solve)) _short[one] ?? one];
  return '  ${solve.slug}: ${solve.tries} tries, ${_minutes(row)} min, '
      'hints ${solve.hints}, ${_mark(row)}; failed: '
      '${failed.isEmpty ? 'none' : failed.join(' ')}; failing codes kept: '
      '${solve.failedCodes.length}';
}

/// What was measured of [solves], without the model.
String measuredText(String unit, List<Solve> solves) {
  final lines = ['measured $unit: ${solves.length} solve(s)'];
  for (final isAfter in const [false, true]) {
    final mine = solves.where((one) => one.isAfterTheory == isAfter);
    final share = _share(shareOf(solves, isAfterTheory: isAfter));
    final totals = failureTotals([...mine.expand(_failures)]);
    lines
      ..add('${isAfter ? 'post' : 'pre'}-theory: one-shot $share; $totals')
      ..addAll(mine.map(_measuredLine));
  }
  return lines.join('\n');
}
