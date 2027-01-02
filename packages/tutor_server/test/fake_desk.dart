/// A database for tests of the SQL practice, the twin of `sql_fakes_twin.py`.
library;

import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/sql/card_spec.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';

void _broken(String text) {
  if (text.contains('no docker')) throw const EngineError('no docker here');
}

/// The real drills with a database that does what the text of a query says.
class FakeDesk extends DrillDesk {
  /// On [drills]; [note] gets each drill that is saved.
  new(super.drills, this.note);

  /// Writes down what was asked.
  final void Function(Object?) note;

  @override
  Future<void> start() async {}

  @override
  Future<RunResult> run(String id, String sql) async {
    final shown = drills.drill(id).tables;
    _broken(sql);
    if (sql.contains('fails')) {
      return const RunResult(
        ok: false,
        error: 'ERROR 1064 (42000): żółw',
        columns: [],
        rows: [],
        expectedRows: [
          ['1'],
        ],
        comparison: Comparison(
          match: false,
          missingRows: [
            ['1'],
          ],
        ),
      );
    }
    final rows = [
      if (sql.contains('long'))
        for (var at = 0; at < 700; at++) ['$at', 'x']
      else if (!sql.contains('empty')) ...[
        ['a', '1'],
        ['NULL', '🐢'],
      ],
    ];
    final isRight = sql.contains('right');
    return RunResult(
      ok: true,
      error: null,
      columns: [...shown.keys.take(1), 'n'],
      rows: rows,
      expectedRows: const [
        ['a', '1'],
      ],
      comparison: Comparison(
        match: isRight,
        cellDiff: [
          if (!isRight)
            for (final (at, row) in rows.indexed)
              (row: at, column: 1, expected: null, actual: row[1]),
        ],
        extraRows: [...rows.skip(1)],
      ),
      remark: isRight ? 'żółw' : null,
    );
  }

  @override
  Future<String> save(DrillSpec spec) async {
    note(['save', spec.id.substring(spec.id.length - 8)]);
    _broken(spec.referenceSql);
    if (spec.referenceSql.contains('refuse')) {
      throw const SpecError('reference output is empty');
    }
    return '01_pivot_sum';
  }

  @override
  Future<Outcome> query(String schema, String query) async {
    _broken(query);
    if (query.contains('HAVING')) {
      return (isOk: false, rows: const <List<String>>[], code: 1111);
    }
    return (
      isOk: true,
      rows: [
        if (!query.contains('IS NULL')) ...[
          ['${schema.length}'],
          ['NULL'],
        ],
      ],
      code: null,
    );
  }
}
