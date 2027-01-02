/// The cards about NULL and joins.
library;

import 'package:tutor_server/src/sql/card_spec.dart';

/// By the concept of the lesson that earns them.
const Map<String, List<SqlCard>> nullCards = {
  'NULL comparisons': [
    SqlCard(
      key: 'null-eq',
      front: 't(x) holds 1 and NULL. What does SELECT x = NULL FROM t return?',
      rule: 'A comparison with NULL is UNKNOWN, never TRUE; test with IS NULL.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'which compares the value 10 to Null, is Unknown: SELECT 10 = NULL '
          '-- Results in Unknown',
      schema: 'CREATE TABLE t (x INT); INSERT INTO t VALUES (1),(NULL);',
      query: 'SELECT x = NULL FROM t',
    ),
    SqlCard(
      key: 'not-unknown',
      front:
          't(x) holds 1 and NULL. What does SELECT NOT (x = 1) FROM t return?',
      rule: 'NOT UNKNOWN is still UNKNOWN (NULL); only the TRUE row flips.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt: 'p NOT p True False False True Unknown Unknown',
      schema: 'CREATE TABLE t (x INT); INSERT INTO t VALUES (1),(NULL);',
      query: 'SELECT NOT (x = 1) FROM t',
    ),
    SqlCard(
      key: 'or-true',
      front: 'What does SELECT NULL OR TRUE return, and why?',
      rule: 'UNKNOWN OR TRUE is TRUE: one TRUE side decides an OR.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'SELECT NULL OR TRUE -- Results in True In this case, the fact '
          'that the value on the left of OR is unknowable is irrelevant',
      query: 'SELECT NULL OR TRUE',
    ),
    SqlCard(
      key: 'and-true',
      front: 'What does SELECT NULL AND TRUE return, and why?',
      rule: 'UNKNOWN AND TRUE is UNKNOWN: an AND needs both sides TRUE.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'p q p OR q p AND q p = q True True True True True True False True '
          'False False True Unknown True Unknown Unknown',
      query: 'SELECT NULL AND TRUE',
    ),
    SqlCard(
      key: 'and-false',
      front: 'What does SELECT NULL AND FALSE return, and why?',
      rule: 'UNKNOWN AND FALSE is FALSE (0): one FALSE side decides an AND.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'False True True False False False False False False True False '
          'Unknown Unknown False Unknown',
      query: 'SELECT NULL AND FALSE',
    ),
    SqlCard(
      key: 'where-true-only',
      front:
          't(x) holds 1, 2 and NULL. What does SELECT x FROM t WHERE x != 1 '
          'return?',
      rule:
          'WHERE keeps only TRUE rows; NULL != 1 is UNKNOWN, so that row is '
          'dropped.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'The WHERE clause causes the DML statement to act on only those '
          'rows for which the predicate evaluates to True.',
      schema: 'CREATE TABLE t (x INT); INSERT INTO t VALUES (1),(2),(NULL);',
      query: 'SELECT x FROM t WHERE x != 1',
    ),
    SqlCard(
      key: 'is-null-fix',
      front:
          't(x) holds 1, 2 and NULL. What does WHERE x != 1 OR x IS NULL '
          'keep?',
      rule: 'IS NULL is TRUE for the NULL row, and UNKNOWN OR TRUE is TRUE.',
      source: 'https://en.wikipedia.org/wiki/Null_%28SQL%29',
      excerpt:
          'The IS NULL and IS NOT NULL predicates (which use a postfix '
          'syntax) test whether data is, or is not, Null.',
      schema: 'CREATE TABLE t (x INT); INSERT INTO t VALUES (1),(2),(NULL);',
      query: 'SELECT x FROM t WHERE x != 1 OR x IS NULL',
    ),
  ],
  'JOIN ON vs WHERE': [
    SqlCard(
      key: 'join-on',
      front:
          'a(id): 1,2; b(a_id,v): (1,x). SELECT a.id, b.v FROM a LEFT JOIN b '
          "ON b.a_id = a.id AND b.v = 'y' returns?",
      rule:
          'A condition in ON only decides matches: every left row survives, '
          'with NULLs.',
      source: 'https://en.wikipedia.org/wiki/Join_%28SQL%29',
      excerpt:
          'always contains all rows of the "left" table (A), even if the '
          'join-condition does not find any matching row in the "right" '
          'table (B).',
      schema:
          'CREATE TABLE a (id INT); CREATE TABLE b (a_id INT, v CHAR(1)); '
          "INSERT INTO a VALUES (1),(2); INSERT INTO b VALUES (1,'x');",
      query:
          "SELECT a.id, b.v FROM a LEFT JOIN b ON b.a_id = a.id AND b.v = 'y'",
    ),
    SqlCard(
      key: 'join-where',
      front:
          'a(id): 1,2; b(a_id,v): (1,x). SELECT a.id, b.v FROM a LEFT JOIN b '
          "ON b.a_id = a.id WHERE b.v = 'y' returns?",
      rule:
          'WHERE filters after the join: NULL-extended rows fail it, so LEFT '
          'acts like INNER.',
      source: 'https://en.wikipedia.org/wiki/Select_%28SQL%29',
      excerpt:
          'The WHERE clause eliminates all rows from the result set where '
          'the comparison predicate does not evaluate to True.',
      schema:
          'CREATE TABLE a (id INT); CREATE TABLE b (a_id INT, v CHAR(1)); '
          "INSERT INTO a VALUES (1),(2); INSERT INTO b VALUES (1,'x');",
      query:
          'SELECT a.id, b.v FROM a LEFT JOIN b ON b.a_id = a.id WHERE b.v = '
          "'y'",
    ),
  ],
  'anti-join': [
    SqlCard(
      key: 'anti-join',
      front:
          'a(id): 1,2; b(a_id,v): (1,x). SELECT a.id FROM a LEFT JOIN b ON '
          'b.a_id = a.id WHERE b.a_id IS NULL returns?',
      rule:
          'Unmatched left rows get NULL right columns; IS NULL on the key '
          'keeps only them.',
      source: 'https://en.wikipedia.org/wiki/Join_%28SQL%29',
      excerpt:
          'if the ON clause matches 0 (zero) rows in B (for a given row in '
          'A), the join will still return a row in the result (for that '
          'row)—but with NULL in each column from B.',
      schema:
          'CREATE TABLE a (id INT); CREATE TABLE b (a_id INT, v CHAR(1)); '
          "INSERT INTO a VALUES (1),(2); INSERT INTO b VALUES (1,'x');",
      query:
          'SELECT a.id FROM a LEFT JOIN b ON b.a_id = a.id WHERE b.a_id IS '
          'NULL',
    ),
  ],
};
