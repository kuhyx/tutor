/// The LeetCode problems that a module prepares for, from the files of
/// leetcode-guard. Without them a draft runs without a list.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

const _most = 60;

/// Reads the two files of the guard.
class UnitProblems {
  /// [curriculum] has the units; [pool] has each problem.
  const new({required this.curriculum, required this.pool, required this.warn});

  /// As the variables of [environment] say, or where the guard keeps them.
  factory here(
    Map<String, String> environment, {
    required void Function(String) warn,
  }) {
    File at(String variable, String usual) => switch (environment[variable]) {
      null || '' => File('${environment['HOME']}/$usual'),
      final path => File(path),
    };
    return UnitProblems(
      curriculum: at(
        'TUTOR_GUARD_CURRICULUM',
        'src/leetcode-guard/leetcode_guard/curriculum.json',
      ),
      pool: at(
        'TUTOR_GUARD_POOL',
        '.local/share/leetcode_guard/pool_cache.json',
      ),
      warn: warn,
    );
  }

  /// The units: their tags, and the modules of the tutor that they map to.
  final File curriculum;

  /// The problems.
  final File pool;

  /// Gets one text for a file that cannot be read.
  final void Function(String) warn;

  /// The free easy problems for [module] of [subject], the most solved first.
  ///
  /// A problem belongs to the last unit, in the order of the guard, that
  /// shares a tag with it.
  List<Json> of(String subject, String module) {
    final units = _units(_read(curriculum));
    final mine = {
      for (final unit in units)
        if (_prepares(unit['tutor'], subject, module)) unit['id'],
    };
    if (mine.isEmpty) return [];
    final problems = switch (_read(pool)) {
      {'problems': final List<Object?> found} => found,
      _ => const <Object?>[],
    };
    final claims = [
      for (final unit in units.reversed)
        (unit['id'], _all(unit['tags']).map(pythonStrOf).toSet()),
    ];
    final found = <(double, Json)>[
      for (final problem in problems)
        if (problem is Json && _isFree(problem))
          if (_owner(claims, _tags(problem)) case final owner?
              when mine.contains(owner))
            (pythonFloatOf(problem['acRate'] ?? 0) ?? 0, problem),
    ];
    // Equal ones stay in the order of the pool.
    final sorted = found.indexed.toList()
      ..sort((one, other) {
        final order = other.$2.$1.compareTo(one.$2.$1);
        return order != 0 ? order : one.$1.compareTo(other.$1);
      });
    return [
      for (final (_, (_, problem)) in sorted.take(_most))
        {
          'slug': pythonStrOf(problem['titleSlug']),
          'title': problem.containsKey('title')
              ? pythonStrOf(problem['title'])
              : '',
          'tags': _tags(problem).toList()..sort(compareByCodePoint),
        },
    ];
  }

  Object? _read(File file) {
    if (!file.existsSync()) return null;
    try {
      return pythonJsonDecode(file.readAsStringSync());
    } on Exception catch (error) {
      warn('leetcode-guard file ${file.path} unreadable: $error');
      return null;
    }
  }
}

List<Object?> _all(Object? value) => value is List<Object?> ? value : const [];

bool _isFree(Json problem) =>
    problem['difficulty'] == 'Easy' && !pythonTruthOf(problem['paidOnly']);

bool _prepares(Object? tutor, String subject, String module) =>
    tutor is Json &&
    tutor['subject'] == subject &&
    _all(tutor['modules']).contains(module);

Object? _owner(List<(Object?, Set<String>)> claims, Set<String> tags) =>
    claims.where((claim) => claim.$2.any(tags.contains)).firstOrNull?.$1;

Set<String> _tags(Json problem) => {
  for (final tag in _all(problem['topicTags']))
    if (tag is Json) pythonStrOf(tag['slug']),
};

/// The units in the order in which they claim; one without a place goes last.
List<Json> _units(Object? read) {
  if (read is! Json) return [];
  final order = [
    for (final unit in _all(read['claim_order'])) pythonStrOf(unit),
  ];
  int place(Json unit) {
    final at = order.indexWhere((id) => id == unit['id']);
    return at < 0 ? order.length : at;
  }

  final units = _all(read['units']).whereType<Json>().indexed.toList()
    ..sort((one, other) {
      final by = place(one.$2).compareTo(place(other.$2));
      return by != 0 ? by : one.$1.compareTo(other.$1);
    });
  return [for (final (_, unit) in units) unit];
}
