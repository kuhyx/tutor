/// Drills and their results as the app gets them (`DOCS-contract-sql.md`).
///
/// A long list is cut, and then its object is marked `truncated`.
library;

import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/store.dart';

const _mostRows = 200;
const _mostCells = 500;

Json _cut(Json whole) {
  var isCut = false;
  final shown = {
    for (final MapEntry(:key, :value) in whole.entries)
      key: switch (value) {
        final List<Object?> list
            when list.length > (key == 'cell_diff' ? _mostCells : _mostRows) =>
          () {
            isCut = true;
            return [...list.take(key == 'cell_diff' ? _mostCells : _mostRows)];
          }(),
        _ => value,
      },
  };
  return {...shown, if (isCut) 'truncated': true};
}

/// One line of the list of drills.
Json metaJson(DrillMeta meta) => {
  'id': meta.id,
  'title': meta.title,
  'topic': meta.topic,
  'kind': meta.kind,
  'source': meta.source,
};

/// Tables by their name.
Json tablesJson(Map<String, Grid> tables) => {
  for (final MapEntry(:key, :value) in tables.entries)
    key: _cut({'columns': value.columns, 'rows': value.rows}),
};

/// A drill without its solution.
Json drillJson(Drill drill) => _cut({
  'meta': metaJson(drill.meta),
  'task_md': drill.task,
  'schema_sql': drill.schemaSql,
  'tables': tablesJson(drill.tables),
  'expected_preview': drill.expectedPreview,
  'query': drill.query,
});

// The database drops an empty place in a list, so that one is an empty text.
List<Object?> _cells(Comparison got) => [
  for (final cell in got.cellDiff)
    [cell.row, cell.column, cell.expected ?? '', cell.actual ?? ''],
];

/// How a query did.
Json runJson(RunResult got) => _cut({
  'ok': got.ok,
  'error': got.error,
  'columns': got.columns,
  'rows': got.rows,
  'expected_rows': got.expectedRows,
  'match': got.match,
  'cell_diff': _cells(got.comparison),
  'extra_rows': got.comparison.extraRows,
  'missing_rows': got.comparison.missingRows,
  'note': got.remark,
});

/// How a prediction did.
Json predictionJson(PredictionResult got) => _cut({
  'match': got.match,
  'cell_diff': _cells(got.comparison),
  'actual_rows': got.actualRows,
  'error': got.error,
  'extra_rows': got.comparison.extraRows,
  'missing_rows': got.comparison.missingRows,
});
