/// The checks of the fields in a request of the phone or the page.
///
/// The fields come from outside: each check gives the value that the handler
/// gets, or throws a [FormatException]. An absent field is null, since the
/// database stores no empty list and no null.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';

/// Makes the value for the handler of what came.
typedef FieldCheck = Object? Function(Object? value);

const _wrong = FormatException('missing or invalid');

/// Refuses the value.
Never refuseField() => throw _wrong;

/// The letters of [text], as Python counts them.
int lengthOf(String text) => text.runes.length;

/// A text of at most [limit] letters that is more than blanks.
FieldCheck textUpTo(int limit) =>
    (value) =>
        value is String &&
            pythonStrip(value).isNotEmpty &&
            lengthOf(value) <= limit
        ? value
        : refuseField();

/// A text of at most [limit] letters, which may be empty.
FieldCheck anyTextUpTo(int limit) =>
    (value) =>
        value is String && lengthOf(value) <= limit ? value : refuseField();

/// A text that [form] matches as a whole.
FieldCheck matching(String form) {
  final whole = RegExp('^(?:$form)\$');
  return (value) =>
      value is String && whole.hasMatch(value) ? value : refuseField();
}

/// One of [words].
FieldCheck oneOf(Set<String> words) =>
    (value) => words.contains(value) ? value : refuseField();

/// A whole number from [low] to [high].
FieldCheck wholeFrom(int low, [int? high]) =>
    (value) => value is int && value >= low && (high == null || value <= high)
    ? value
    : refuseField();

/// [check], or [otherwise] for an absent field.
FieldCheck optional(FieldCheck check, [Object? otherwise]) =>
    (value) => value == null ? otherwise : check(value);

/// A list of at most [limit] values that each pass [check]; an absent one is
/// empty.
FieldCheck listOf(FieldCheck check, int limit) =>
    (value) => switch (value) {
      null => const <Object?>[],
      final List<Object?> all when all.length <= limit => [...all.map(check)],
      _ => refuseField(),
    };

/// True or false.
Object? flag(Object? value) => value is bool ? value : refuseField();

/// True or false; absent is false.
final FieldCheck optionalFlag = optional(flag, false);

/// The id of a subject, a module or a card.
Object? slugField(Object? value) =>
    value is String && isSlug(value) ? value : refuseField();

/// The same, or null.
final FieldCheck optionalSlug = optional(slugField);

/// The id of a request, a question or an upload.
Object? ulidField(Object? value) =>
    value is String && isUlid(value) ? value : refuseField();

/// The id of an exercise, an interview or a task.
final FieldCheck hexId = matching('[0-9a-f]{12}');

/// A day that is in the calendar, as YYYY-MM-DD.
Object? dayField(Object? value) =>
    value is String &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
        Day.tryParse(value) != null
    ? value
    : refuseField();

/// The object [value]; anything else has no fields.
Json fieldsOf(Object? value) => value is Json ? value : const {};
