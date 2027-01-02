/// The fields of the requests about SQL, LeetCode, the mock interviews and the
/// practice.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/relay/field_checks.dart';
import 'package:tutor_server/src/store.dart';

const _maxText = 8000;
const _maxResultRows = 20;
const _languages = {
  'mysql', 'postgresql', 'python3', 'javascript', 'typescript', //
};
const _topics = {
  'basics', 'pivot', 'dates', 'number-format', 'joins-null', //
  'group-having', 'window', 'strings',
};

final FieldCheck _text = textUpTo(_maxText);
final FieldCheck _sqlId = matching('[A-Za-z0-9_.-]{1,64}');
final FieldCheck _repo = matching('[A-Za-z0-9][A-Za-z0-9._-]{0,99}');
final FieldCheck _commit = matching('[0-9a-f]{7,40}');

Object? _name(Object? value) => pythonStrip(textUpTo(60)(value)! as String);

/// A table that he says a problem has.
Object? _table(Object? value) {
  final given = fieldsOf(value);
  final columns = given['properties'];
  return {
    'name': _name(given['name']),
    'aliases': listOf(_name, 12)(given['aliases']),
    'properties': columns is List && columns.isNotEmpty
        ? listOf(_name, 12)(columns)
        : refuseField(),
  };
}

/// What a hint may read of the result of a run.
Object? _lastResult(Object? value) {
  if (value is! Json) refuseField();
  return {
    for (final key in ['ok', 'match'])
      if (value[key] case final bool is_) key: is_,
    if (value['error'] case final String error)
      'error': String.fromCharCodes(error.runes.take(_maxText)),
    for (final key in ['columns', 'rows', 'cell_diff'])
      if (value[key] case final List<Object?> rows)
        key: [...rows.take(_maxResultRows)],
  };
}

Object? _row(Object? value) =>
    value is List ? listOf(anyTextUpTo(200), 30)(value) : refuseField();

Object? _path(Object? value) =>
    value is String &&
        value.isNotEmpty &&
        lengthOf(value) <= 400 &&
        !value.startsWith('/') &&
        !value.split('/').contains('..')
    ? value
    : refuseField();

/// A file or a commit of a repo.
Object? _attachment(Object? value) => switch (value) {
  {'repo': final repo, 'path': final path} when value.length == 2 => {
    'repo': _repo(repo),
    'path': _path(path),
  },
  {'repo': final repo, 'commit': final commit} when value.length == 2 => {
    'repo': _repo(repo),
    'commit': _commit(commit),
  },
  _ => refuseField(),
};

/// The fields of each kind.
final Map<String, Map<String, FieldCheck>> drillFields = {
  'sql_list': {},
  'sql_get': {'id': _sqlId},
  'sql_run': {'id': _sqlId, 'sql': _text},
  'sql_predict': {'id': _sqlId, 'grid': listOf(_row, 60)},
  'sql_hint': {
    'id': _sqlId,
    'sql': optional(anyTextUpTo(_maxText), ''),
    'last_result': optional(_lastResult),
    'history': listOf(anyTextUpTo(500), 10),
  },
  'sql_generate': {
    'topic': oneOf(_topics),
    'difficulty': optional(oneOf({'easy', 'medium', 'hard'}), 'medium'),
  },
  'sql_lesson_turn': {
    'topic': oneOf(_topics),
    'lesson_id': optional(hexId),
    'answer': optional(textUpTo(2000)),
  },
  'lc_list': {},
  'lc_open': {
    'problem': optional(textUpTo(200)),
    'statement': optional(_text),
    'title': optional(textUpTo(120)),
    'lang': optional(oneOf(_languages)),
    'lc_id': optional(hexId),
  },
  'lc_turn': {
    'lc_id': hexId,
    'text': _text,
    'intent': optional(oneOf({'chat', 'solved'}), 'chat'),
  },
  'lc_run': {'lc_id': hexId, 'lang': oneOf(_languages), 'code': _text},
  'lc_cards': {'lc_id': hexId, 'confirm': listOf(_table, 5)},
  'mock': {
    'op': oneOf({'start', 'next', 'answer', 'run', 'finish', 'get'}),
    'mock_id': optional(hexId),
    'minutes': optional(wholeFrom(5, 180), 60),
    'blocks': optionalFlag,
    // Three hours have twelve sections.
    'block': optional(wholeFrom(0, 11)),
    'task': optional(matching('[a-z0-9_]{1,24}')),
    'answer': optional(anyTextUpTo(_maxText), ''),
    'ts': optional(wholeFrom(1)),
  },
  'practice_open': {
    'subject': slugField,
    'module': slugField,
    'kind': oneOf({'scenario', 'own_code', 'lab'}),
    'repo': optional(_repo),
    'new': optionalFlag,
  },
  'practice_turn': {
    'practice_id': hexId,
    'text': _text,
    'attach': optional(_attachment),
  },
  'practice_run': {'practice_id': hexId, 'code': _text},
  'rework_open': {
    'subject': slugField,
    'module': slugField,
    'slug': (value) =>
        matching('[a-z0-9]+(?:-[a-z0-9]+)*')(anyTextUpTo(120)(value)),
  },
  'rework_turn': {'rework_id': hexId, 'text': _text},
};
