/// The signed rows of `module_state.json`: the last one of each module, and a
/// new one. leetcode-guard reads them.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// The `kind` of such a row.
const moduleStateKind = 'module_state';

/// A subject and one of its modules.
typedef ModuleRef = (String subject, String module);

ModuleRef _refOf(Json detail) =>
    (pythonStrOf(detail['subject']), pythonStrOf(detail['module']));

/// Whether each module is done, by its last row that [key] signed.
Map<ModuleRef, bool> latestStates(List<Object?> rows, List<int> key) => {
  for (final row in rows)
    if (row case {'kind': moduleStateKind, 'detail': final Json detail})
      if (rowIsGenuine(row as Json, key))
        _refOf(detail): detail['done'] == true,
};

/// The modules with a row of another key that no later row of [key] replaces.
///
/// The tutor moves between two PCs, each with its own key. Until a later row
/// is on file, leetcode-guard answers "cannot check". A row from after [now]
/// is left out: a new row could not replace it, and each start would add one.
Set<ModuleRef> shadowedModules(List<Object?> rows, List<int> key, double now) {
  final good = <ModuleRef, num>{};
  final bad = <ModuleRef, num>{};
  for (final row in rows) {
    if (row
        case {
          'kind': moduleStateKind,
          'detail': {'at': final num at} && final Json detail,
        }
        when at < now) {
      (rowIsGenuine(row as Json, key) ? good : bad).update(
        _refOf(detail),
        (old) => max(old, at),
        ifAbsent: () => at,
      );
    }
  }
  return {
    for (final MapEntry(key: ref, value: at) in bad.entries)
      if ((good[ref] ?? double.negativeInfinity) <= at) ref,
  };
}

/// A signed row that says whether [ref] is done. Its number counts every row
/// of [ref], whoever signed it.
Json moduleRow(
  List<Object?> rows,
  ModuleRef ref, {
  required bool isDone,
  required double at,
  required List<int> key,
}) {
  final (subject, module) = ref;
  final prefix = 'state:$subject:$module:';
  final before = rows.where(
    (row) =>
        row is Json && pythonStrOf(row['entry_id'] ?? '').startsWith(prefix),
  );
  final row = <String, Object?>{
    'kind': moduleStateKind,
    'entry_id': '$prefix${before.length + 1}',
    'day': '${dayOfSeconds(at)}',
    'detail': {'subject': subject, 'module': module, 'done': isDone, 'at': at},
  };
  return row..['hmac'] = rowSignature(row, key);
}
