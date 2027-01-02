/// What the guided lessons about SQL teach.
library;

/// A concept with its goal; [dataset] is the built-in drill whose tables its
/// queries run on.
typedef SqlConcept = ({String title, String dataset, String goal});

/// By topic, in order.
const Map<String, List<SqlConcept>> sqlLessonPlan = {
  'basics': [
    (
      title: 'NULL comparisons',
      dataset: 't01_null_not_equal',
      goal:
          'A comparison with NULL (=, !=, <, NOT ...) is UNKNOWN, never true '
          'or false; WHERE keeps only rows that are TRUE; IS NULL is the '
          'only test.',
    ),
    (
      title: 'JOIN ON vs WHERE',
      dataset: 't03_left_join_on',
      goal:
          'In a LEFT JOIN a condition in ON only decides which right rows '
          'match (unmatched left rows survive with NULLs); the same '
          'condition in WHERE filters the joined rows and drops them.',
    ),
  ],
  'joins-null': [
    (
      title: 'anti-join',
      dataset: 't05_anti_join',
      goal:
          'Rows with no match: LEFT JOIN then WHERE right.key IS NULL (or '
          'NOT EXISTS); NOT IN breaks when the subquery yields a NULL.',
    ),
  ],
  'group-having': [
    (
      title: 'WHERE vs HAVING',
      dataset: '09_group_having',
      goal:
          'WHERE filters rows before grouping, HAVING filters groups after '
          'aggregation; aggregates are only allowed in HAVING.',
    ),
  ],
  'pivot': [
    (
      title: 'pivot with SUM(CASE WHEN)',
      dataset: '01_pivot_sum',
      goal:
          'One output column per category via SUM(CASE WHEN cat = x THEN v '
          'ELSE 0 END) with GROUP BY the row key; ELSE NULL vs 0 changes '
          'empty cells.',
    ),
  ],
  'dates': [
    (
      title: 'date bucketing',
      dataset: '03_month_bucket',
      goal:
          'Group by a month with DATE_FORMAT / YEAR+MONTH, never by raw '
          'datetimes; boundaries (first/last day, BETWEEN with times) matter.',
    ),
  ],
  'number-format': [
    (
      title: 'integer division and rounding',
      dataset: '06_number_traps',
      goal:
          '/ is decimal division in MySQL, DIV is integer; ROUND and CAST '
          'change what is printed; AVG of integers is decimal.',
    ),
  ],
  'window': [
    (
      title: 'top-N per group with window functions',
      dataset: '10_window_topn',
      goal:
          'ROW_NUMBER/RANK/DENSE_RANK with PARTITION BY and ORDER BY; ties '
          'are where the three differ; WHERE cannot filter a window result '
          'directly.',
    ),
  ],
  'strings': [
    (
      title: 'CONCAT, percentages and formatting',
      dataset: '12_concat_percent',
      goal:
          'CONCAT with NULL is NULL; percent = part * 100.0 / total; ROUND '
          'and CONCAT decide the exact printed text.',
    ),
  ],
};
