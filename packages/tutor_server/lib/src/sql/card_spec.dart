/// One card about SQL: its front and its rule are written by hand, but the
/// result in its back is what MySQL prints, so no card can claim another one.
library;

/// What the database gave for a query: rows, or the [code] of an error.
typedef Outcome = ({bool isOk, List<List<String>> rows, int? code});

/// Runs a query on new tables.
typedef RunQuery = Future<Outcome> Function(String schema, String query);

/// A card of the bank.
class SqlCard {
  /// Without a [query] its back is the [rule] alone.
  const new({
    required this.key,
    required this.front,
    required this.rule,
    required this.source,
    required this.excerpt,
    this.schema = '',
    this.query = '',
  });

  /// What it is called in the bank.
  final String key;

  /// The question.
  final String front;

  /// What to remember, in one line.
  final String rule;

  /// The address of its page.
  final String source;

  /// What the page says about it.
  final String excerpt;

  /// Makes its tables.
  final String schema;

  /// The query of its front.
  final String query;

  /// The id of the card in the subject.
  String get id => 'sql-$key';

  /// Its back, with the result that [run] gives.
  Future<String> back(RunQuery run) async =>
      query.isEmpty ? rule : '${resultLine(await run(schema, query))} $rule';
}

/// [outcome] in one short line.
String resultLine(Outcome outcome) {
  final rows = outcome.rows;
  if (!outcome.isOk) return 'ERROR ${outcome.code}.';
  if (rows.isEmpty) return 'No rows.';
  return rows.every((row) => row.length == 1)
      ? '${rows.map((row) => row.single).join(', ')}.'
      : '${rows.map((row) => '(${row.join(',')})').join(' ')}.';
}
