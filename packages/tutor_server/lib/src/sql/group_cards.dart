/// The cards about groups, pivots, dates, numbers and texts.
library;

import 'package:tutor_server/src/sql/card_spec.dart';

/// By the concept of the lesson that earns them.
const Map<String, List<SqlCard>> groupCards = {
  'WHERE vs HAVING': [
    SqlCard(
      key: 'exec-order',
      front:
          'In what logical order does SQL evaluate FROM, WHERE, GROUP BY, '
          'HAVING, SELECT, ORDER BY and LIMIT?',
      rule:
          'FROM/JOIN, WHERE, GROUP BY, HAVING, SELECT, ORDER BY, LIMIT: '
          'WHERE sees no SELECT aliases or aggregates.',
      source: 'https://www.postgresql.org/docs/current/sql-select.html',
      excerpt:
          'If the HAVING clause is present, it eliminates groups that do not '
          'satisfy the given condition. (See GROUP BY Clause and HAVING '
          'Clause below.) Although query output columns are nominally '
          'computed in the next step',
    ),
    SqlCard(
      key: 'alias-where',
      front:
          't(x): 1,2. What does SELECT x * 2 AS d FROM t WHERE d > 2 return?',
      rule:
          'WHERE runs before SELECT, so the alias d does not exist yet there.',
      source: 'https://www.postgresql.org/docs/current/sql-select.html',
      excerpt:
          "An output column's name can be used to refer to the column's "
          'value in ORDER BY and GROUP BY clauses, but not in the WHERE or '
          'HAVING clauses; there you must write out the expression instead.',
      schema: 'CREATE TABLE t (x INT); INSERT INTO t VALUES (1),(2);',
      query: 'SELECT x * 2 AS d FROM t WHERE d > 2',
    ),
    SqlCard(
      key: 'agg-where',
      front:
          't(g,v): (a,1),(a,2),(b,1). What does SELECT g FROM t WHERE SUM(v) '
          '> 1 GROUP BY g return?',
      rule:
          'WHERE runs before grouping, so aggregates are not allowed in it; '
          'use HAVING.',
      source: 'https://www.postgresql.org/docs/current/tutorial-agg.html',
      excerpt:
          'Thus, the WHERE clause must not contain aggregate functions; it '
          'makes no sense to try to use an aggregate to determine which rows '
          'will be inputs to the aggregates.',
      schema:
          'CREATE TABLE t (g CHAR(1), v INT); INSERT INTO t VALUES '
          "('a',1),('a',2),('b',1);",
      query: 'SELECT g FROM t WHERE SUM(v) > 1 GROUP BY g',
    ),
    SqlCard(
      key: 'having-groups',
      front:
          't(g,v): (a,1),(a,2),(b,1). SELECT g, SUM(v) FROM t GROUP BY g '
          'HAVING SUM(v) > 1 returns?',
      rule:
          'HAVING filters whole groups after aggregation; WHERE filters rows '
          'before.',
      source: 'https://www.postgresql.org/docs/current/tutorial-agg.html',
      excerpt:
          'WHERE selects input rows before groups and aggregates are '
          'computed (thus, it controls which rows go into the aggregate '
          'computation), whereas HAVING selects group rows after groups and '
          'aggregates are computed.',
      schema:
          'CREATE TABLE t (g CHAR(1), v INT); INSERT INTO t VALUES '
          "('a',1),('a',2),('b',1);",
      query: 'SELECT g, SUM(v) FROM t GROUP BY g HAVING SUM(v) > 1',
    ),
    SqlCard(
      key: 'having-alias',
      front:
          't(g,v): (a,1),(a,2),(b,1). SELECT g, SUM(v) AS s FROM t GROUP BY '
          'g HAVING s > 1 returns?',
      rule:
          'MySQL allows the alias in HAVING; portable SQL needs HAVING '
          'SUM(v) > 1.',
      source: 'https://www.postgresql.org/docs/current/sql-select.html',
      excerpt:
          "An output column's name can be used to refer to the column's "
          'value in ORDER BY and GROUP BY clauses, but not in the WHERE or '
          'HAVING clauses; there you must write out the expression instead.',
      schema:
          'CREATE TABLE t (g CHAR(1), v INT); INSERT INTO t VALUES '
          "('a',1),('a',2),('b',1);",
      query: 'SELECT g, SUM(v) AS s FROM t GROUP BY g HAVING s > 1',
    ),
  ],
  'pivot with SUM(CASE WHEN)': [
    SqlCard(
      key: 'pivot-case',
      front:
          's(r,cat,v): (A,x,1),(A,y,2),(B,x,3). SELECT r, SUM(CASE WHEN cat '
          "= 'x' THEN v END) FROM s GROUP BY r returns?",
      rule:
          "CASE keeps v only where cat = 'x'; SUM per group makes one pivot "
          'column.',
      source:
          'https://www.postgresql.org/docs/current/functions-conditional.html',
      excerpt:
          "If the condition's result is true, the value of the CASE "
          'expression is the result that follows the condition, and the '
          'remainder of the CASE expression is not processed.',
      schema:
          'CREATE TABLE s (r CHAR(1), cat CHAR(1), v INT); INSERT INTO s '
          "VALUES ('A','x',1),('A','y',2),('B','x',3);",
      query: "SELECT r, SUM(CASE WHEN cat = 'x' THEN v END) FROM s GROUP BY r",
    ),
    SqlCard(
      key: 'empty-null',
      front:
          "s(r,cat,v): (A,x,1),(B,y,2). SELECT r, SUM(CASE WHEN cat = 'x' "
          'THEN v END) FROM s GROUP BY r returns?',
      rule:
          'No matching rows leaves SUM(NULLs) = NULL; use ELSE 0 or '
          'COALESCE(SUM(...), 0).',
      source:
          'https://www.postgresql.org/docs/current/functions-conditional.html',
      excerpt:
          'If the ELSE clause is omitted and no condition is true, the '
          'result is null.',
      schema:
          'CREATE TABLE s (r CHAR(1), cat CHAR(1), v INT); INSERT INTO s '
          "VALUES ('A','x',1),('B','y',2);",
      query: "SELECT r, SUM(CASE WHEN cat = 'x' THEN v END) FROM s GROUP BY r",
    ),
    SqlCard(
      key: 'null-cat',
      front:
          "s(cat,v): (x,1),(NULL,5). SELECT SUM(CASE WHEN cat = 'x' THEN v "
          'END), SUM(v) FROM s returns?',
      rule:
          "cat = 'x' is UNKNOWN for the NULL category, so that row is in no "
          'pivot column.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'Because the expression i = NULL evaluates to Unknown no matter '
          'what value column i contains (even if it contains Null)',
      schema:
          'CREATE TABLE s (cat CHAR(1), v INT); INSERT INTO s VALUES '
          "('x',1),(NULL,5);",
      query: "SELECT SUM(CASE WHEN cat = 'x' THEN v END), SUM(v) FROM s",
    ),
  ],
  'date bucketing': [
    SqlCard(
      key: 'date-ym',
      front:
          'e(d) = 2026-10-14 15:30:45. What does SELECT DATE_FORMAT(d, '
          "'%Y-%m') FROM e return?",
      rule:
          '%Y is the 4-digit year, %m the 2-digit month number: GROUP BY it '
          'for months.',
      source: 'https://mariadb.com/kb/en/date_format/',
      excerpt:
          '%x Year with 4 digits when first day of the week is Monday. Used '
          'with %v. %Y Year with 4 digits.',
      schema:
          "CREATE TABLE e (d DATETIME); INSERT INTO e VALUES ('2026-10-14 "
          "15:30:45');",
      query: "SELECT DATE_FORMAT(d, '%Y-%m') FROM e",
    ),
    SqlCard(
      key: 'date-month-name',
      front:
          'e(d) = 2026-10-14 15:30:45. What does SELECT DATE_FORMAT(d, '
          "'%d:%M') FROM e return?",
      rule: '%M is the month NAME, %m the number: use %d:%m for 14:10.',
      source: 'https://mariadb.com/kb/en/date_format/',
      excerpt:
          '%M Full month name in current locale (Variable lc_time_names ). '
          '%m Month with 2 digits.',
      schema:
          "CREATE TABLE e (d DATETIME); INSERT INTO e VALUES ('2026-10-14 "
          "15:30:45');",
      query: "SELECT DATE_FORMAT(d, '%d:%M') FROM e",
    ),
    SqlCard(
      key: 'date-hour-min',
      front:
          'e(d) = 2026-10-14 15:30:45. What does SELECT DATE_FORMAT(d, '
          "'%H:%i') FROM e return?",
      rule: '%H is the hour 00-23 and %i the minutes; %m would be the month.',
      source: 'https://mariadb.com/kb/en/date_format/',
      excerpt:
          '%H Hour with 2 digits between 00-23. %h Hour with 2 digits '
          'between 01-12. %I Hour with 2 digits between 01-12. %i Minute '
          'with 2 digits.',
      schema:
          "CREATE TABLE e (d DATETIME); INSERT INTO e VALUES ('2026-10-14 "
          "15:30:45');",
      query: "SELECT DATE_FORMAT(d, '%H:%i') FROM e",
    ),
  ],
  'integer division and rounding': [
    SqlCard(
      key: 'avg-int',
      front: 't(v) holds 2 and 3. What does SELECT AVG(v) FROM t return?',
      rule: 'AVG of integers is a decimal with 4 places; ROUND it for output.',
      source: 'https://mariadb.com/kb/en/avg/',
      excerpt:
          'This function computes the arithmetic mean of a numeric '
          'expression, ignoring NULL values.',
      schema: 'CREATE TABLE t (v INT); INSERT INTO t VALUES (2),(3);',
      query: 'SELECT AVG(v) FROM t',
    ),
    SqlCard(
      key: 'div-int',
      front:
          'What does SELECT 5 / 2 return in MySQL: 2, 2.5 or something else?',
      rule: '/ is decimal division with 4 places; DIV is integer division.',
      source: 'https://mariadb.com/kb/en/division-operator/',
      excerpt:
          'The result keeps extra decimal places set by '
          'div_precision_increment, and dividing by zero returns NULL.',
      query: 'SELECT 5 / 2',
    ),
    SqlCard(
      key: 'round-2',
      front: 'What does SELECT ROUND(5 / 2, 2), ROUND(8 / 2, 2) return?',
      rule: 'ROUND(x, 2) on a decimal always prints 2 decimals, even 4.00.',
      source: 'https://mariadb.com/kb/en/round/',
      excerpt:
          'Rounds the argument X to D decimal places. D defaults to 0 if not '
          'specified.',
      query: 'SELECT ROUND(5 / 2, 2), ROUND(8 / 2, 2)',
    ),
  ],
  'CONCAT, percentages and formatting': [
    SqlCard(
      key: 'quotes',
      front:
          'Which quotes delimit a string literal in standard SQL, and what '
          'do double quotes mean there?',
      rule:
          "Single quotes: 'abc'. Double quotes delimit identifiers (names); "
          'MySQL tolerates strings in them, other databases do not.',
      source: 'https://www.postgresql.org/docs/current/sql-syntax-lexical.html',
      excerpt:
          'A string constant in SQL is an arbitrary sequence of characters '
          "bounded by single quotes ( ' ), for example 'This is a string'",
    ),
  ],
};
