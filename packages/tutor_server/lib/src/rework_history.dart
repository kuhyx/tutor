/// What he did on one LeetCode problem, as the lesson and the chat about it
/// read it.
///
/// It comes from `history/<slug>.json` and `attempts.json` of leetcode-guard
/// and from `lc_sessions` of the coach. It is only shown and decides nothing.
/// Anyone can edit these files, so what is missing or broken is left out, and
/// each part has a limit.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The head of the source of each card that repeats a problem.
const reworkHost = 'https://rework.leetcode-coach.invalid';

const _mostSubmissions = 8;
const _mostCode = 1500;
const _mostDays = 10;
const _mostSessions = 3;
const _mostSaid = 6;
const _mostWords = 400;
const _mostStatement = 3000;
const _nothing = 'No history of this problem on file.';
// It names a file, so it is never `../x`.
final _slug = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

/// The problem of a card whose source is below [reworkHost]; else null.
String? slugOf(String source) {
  if (!source.startsWith('$reworkHost/')) return null;
  final path = source.substring(reworkHost.length + 1);
  final slug = path.split(RegExp('[/?#]')).first;
  return _slug.hasMatch(slug) ? slug : null;
}

/// The text for the model, and how much of each kind is in it.
typedef Rework = ({String text, int submissions, int days, int sessions});

/// The objects in a list, or in the values of an object.
List<Json> objectsIn(Object? value) => switch (value) {
  final Json found => [...found.values.whereType<Json>()],
  final List<Object?> found => [...found.whereType<Json>()],
  _ => [],
};

String _cap(String text, int most) =>
    lengthOf(text) <= most ? text : '${firstChars(text, most)} [...]';

int _number(Object? value) => switch (value) {
  final num found => found.toInt(),
  true => 1,
  _ => 0,
};

/// The newest first; those of one age stay in their order.
List<Json> _newest<K>(
  List<Json> rows,
  K Function(Json) keyOf,
  int Function(K, K) compare,
) {
  final sorted = [for (final (at, row) in rows.indexed) (at, keyOf(row), row)]
    ..sort((one, other) {
      final order = compare(other.$2, one.$2);
      return order == 0 ? one.$1.compareTo(other.$1) : order;
    });
  return [for (final one in sorted) one.$3];
}

String _code(String code) => '\n```\n${_cap(code, _mostCode)}\n```';

/// Reads what the guard and the coach keep.
class ReworkHistory {
  /// From the folder of the [guard] and the [sessions] of the coach.
  const new({required this.guard, required this.sessions, required this.warn});

  /// For the data folder [data]; `TUTOR_GUARD_DATA` moves that of the guard.
  factory ofUser(
    Directory data, {
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final said = env['TUTOR_GUARD_DATA'] ?? '';
    return ReworkHistory(
      guard: Directory(
        said.isEmpty ? '${env['HOME']}/.local/share/leetcode_guard' : said,
      ),
      sessions: Directory('${data.path}/lc_sessions'),
      warn: warn,
    );
  }

  /// The data of leetcode-guard.
  final Directory guard;

  /// One file for each session of the coach.
  final Directory sessions;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// What is in [file]; null when it is missing or broken.
  Object? read(File file) {
    if (!file.existsSync()) return null;
    try {
      return pythonJsonDecodeBytes(file.readAsBytesSync());
    } on FileSystemException catch (error) {
      warn('rework context: ${file.path} is unreadable: $error');
    } on FormatException catch (error) {
      warn('rework context: ${file.path} is unreadable: $error');
    }
    return null;
  }

  List<Json> _rows(String name, String key) =>
      switch (read(File('${guard.path}/$name'))) {
        final Json raw => objectsIn(raw[key]),
        _ => const [],
      };

  List<String> _submissions(String slug) {
    final rows = _newest(
      _rows('history/$slug.json', 'submissions'),
      (row) => _number(row['timestamp']),
      (one, other) => one.compareTo(other),
    );
    return [
      for (final row in rows.take(_mostSubmissions))
        [
              switch (_number(row['timestamp'])) {
                0 => '?',
                final at => '${dayOfSeconds(at.toDouble())}',
              },
              for (final key in ['status', 'lang', 'runtime', 'memory'])
                if (pythonTruthOf(row[key])) pythonStrOf(row[key]),
            ].join(' ') +
            switch (row['code']) {
              final String code when code.isNotEmpty => _code(code),
              _ => '',
            },
    ];
  }

  List<String> _days(String slug) {
    final rows = _newest(
      [
        for (final row in _rows('attempts.json', 'records'))
          if (row['slug'] == slug) row,
      ],
      (row) => pythonStrOf(row['day']),
      compareByCodePoint,
    );
    return [for (final row in rows.take(_mostDays)) _day(row)];
  }

  String _day(Json row) {
    // One is `[seconds, tab]`.
    final beats = [
      for (final beat in row['beats'] as List<Object?>? ?? const [])
        if (beat case [_, final tab]) pythonStrOf(tab),
    ];
    final tabs = [...beats.toSet()]..sort(compareByCodePoint);
    final sent = [
      for (final one in objectsIn(row['submissions']))
        pythonStrOf(one['status']),
    ];
    String orNone(List<String> some) => some.isEmpty ? 'none' : some.join(', ');
    final day = row.containsKey('day') ? pythonStrOf(row['day']) : '?';
    final theory = textOr(row['theory_at_solve']);
    return '$day: ${beats.length} beats (${orNone(tabs)}); '
        'submissions: ${orNone(sent)}; '
        'theory at solve: ${theory.isEmpty ? '?' : theory}';
  }

  /// Each session of the coach on [slug], the newest first.
  List<Json> sessionsOf(String slug) {
    if (!sessions.existsSync()) return [];
    final files = [
      for (final one in sessions.listSync())
        if (one is File && one.path.endsWith('.json')) one,
    ]..sort((one, other) => compareByCodePoint(one.path, other.path));
    return _newest(
      [
        for (final found in files.map(read))
          if (found is Json && found['slug'] == slug) found,
      ],
      (one) => _number(one['updated_ms']),
      (one, other) => one.compareTo(other),
    );
  }

  /// All that is known of [slug].
  Rework of(String slug) {
    final sent = _submissions(slug);
    final days = _days(slug);
    final talks = [...sessionsOf(slug).take(_mostSessions)];
    final statement = talks
        .map((one) => textOr(one['statement_md']))
        .firstWhere((one) => one.isNotEmpty, orElse: () => '');
    final parts = [
      if (statement.isNotEmpty)
        'Statement:\n${_cap(statement, _mostStatement)}',
      if (sent.isNotEmpty) 'Submissions, newest first:\n- ${sent.join('\n- ')}',
      if (days.isNotEmpty)
        'Days worked on it (browser beats):\n- ${days.join('\n- ')}',
      ...talks.map(_talk),
    ];
    return (
      text: parts.isEmpty ? _nothing : parts.join('\n\n'),
      submissions: sent.length,
      days: days.length,
      sessions: talks.length,
    );
  }
}

String _head(Json state) =>
    'Coach session (${pythonStrOf(state['phase'])}, '
    '${pythonStrOf(state['title'])})';

String _said(Json entry) =>
    '${pythonTruthOf(entry['mine']) ? 'kuhy' : 'coach'}: '
    '${_cap(pythonStrOf(entry['md']), _mostWords)}';

String _talk(Json state) {
  final said = objectsIn(state['thread']);
  final (belief, code) = (textOr(state['belief']), textOr(state['last_code']));
  return [
    _head(state),
    if (belief.isNotEmpty) 'Opening belief: $belief',
    if (code.isNotEmpty) 'Last code:${_code(code)}',
    for (final one in said.skip(max(0, said.length - _mostSaid))) _said(one),
  ].join('\n');
}
