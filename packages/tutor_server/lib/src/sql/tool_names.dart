/// The functions and clauses that a text gives away.
library;

import 'package:python_compat/python_compat.dart';

// Words that only SQL has count in any case, common English ones (format,
// case, count) only when they are written as SQL. A call always counts.
final List<RegExp> _names = [
  pythonRegExp(
    r'\b(?:round|cast|convert|ifnull|coalesce|nullif|date_format|str_to_date|'
    r'date_add|date_sub|datediff|row_number|dense_rank|substring|truncate)\b',
    ignoreCase: true,
  ),
  pythonRegExp(
    r'\b(?:FORMAT|CASE|COUNT|SUM|AVG|MIN|MAX|CONCAT|RANK|FLOOR|CEIL|DECIMAL|'
    r'GROUP BY|ORDER BY|HAVING|JOIN|LIKE|EXTRACT|OVER)\b',
  ),
];
final RegExp _call = pythonRegExp(r'\b(\w+)\(');

/// Those of [text], in small letters.
Set<String> toolsNamed(String text) => {
  for (final names in _names)
    for (final found in names.allMatches(text)) found[0]!.toLowerCase(),
  for (final found in _call.allMatches(text)) found[1]!.toLowerCase(),
};
