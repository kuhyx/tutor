/// Which modules of the LeetCode subjects may be taught now: leetcode-guard
/// says it in the signed row of `theory_phase.json`
/// (`DOCS-contract-theory-phase.md`).
///
/// A file that is missing, broken or not signed lets nothing be taught.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// The subjects that ask the guard.
const gatedSubjects = {
  'leetcode-easy-algorithms-in-typescript',
  'javascript-and-pandas-for-leetcode-easy',
};

const _phases = {'theory', 'solve', 'none'};

/// What the guard lets be taught.
typedef Grant = ({String unit, Set<(String subject, String module)> modules});

/// The file of the guard.
class TheoryPhase {
  /// Reads [file], which [keyFile] signs; [warn] gets why nothing is taught.
  new({required this.file, required this.keyFile, required this.warn});

  /// The file in use; `TUTOR_THEORY_PHASE` moves it for a test.
  factory ofUser({
    required File keyFile,
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final said = env['TUTOR_THEORY_PHASE'] ?? '';
    final usual = '${env['HOME']}/.local/share/leetcode_guard';
    return TheoryPhase(
      file: File(said.isEmpty ? '$usual/theory_phase.json' : said),
      keyFile: keyFile,
      warn: warn,
    );
  }

  /// Where the guard writes.
  final File file;

  /// The signing key.
  final File keyFile;

  /// Gets a failure once: each publish of a plan reads the file again.
  final void Function(String) warn;

  String _lastFailure = '';

  /// What the guard lets be taught; null when that is not known.
  Grant? read() {
    final Grant? grant;
    try {
      final row = pythonJsonDecodeBytes(file.readAsBytesSync());
      grant = _grantOf(row, _keyOf(keyFile.readAsBytesSync()));
    } on FileSystemException catch (error) {
      return _fail('theory phase unreadable, nothing teachable: $error');
    } on FormatException catch (error) {
      return _fail('theory phase unreadable, nothing teachable: $error');
    }
    if (grant == null) {
      return _fail('theory phase is no signed row, nothing teachable');
    }
    _lastFailure = '';
    return grant;
  }

  Grant? _fail(String why) {
    if (why != _lastFailure) warn('${file.path}: $why');
    _lastFailure = why;
    return null;
  }

  /// Those of [modules] of [subject] that nobody may teach now.
  Set<String> refused(String subject, Iterable<String> modules) {
    if (!gatedSubjects.contains(subject) || modules.isEmpty) return const {};
    final allowed = read()?.modules ?? const {};
    return {
      for (final module in modules)
        if (!allowed.contains((subject, module))) module,
    };
  }

  /// [plan] as it is published: in a gated subject each module says whether it
  /// is `teachable`. The file never holds that.
  Json? overlay(String subject, Json? plan) {
    if (!gatedSubjects.contains(subject) || plan == null) return plan;
    final modules = [...?(plan['modules'] as List<Object?>?)?.cast<Json>()];
    final held = refused(subject, [
      for (final module in modules) pythonStrOf(module['id']),
    ]);
    return {
      ...plan,
      'modules': [
        for (final module in modules)
          {...module, 'teachable': !held.contains(module['id'])},
      ],
    };
  }
}

List<int> _keyOf(List<int> bytes) {
  bool isBlank(int byte) => byte == 32 || (byte >= 9 && byte <= 13);
  final from = bytes.indexWhere((byte) => !isBlank(byte));
  if (from < 0) return const [];
  return bytes.sublist(
    from,
    bytes.lastIndexWhere((byte) => !isBlank(byte)) + 1,
  );
}

Grant? _grantOf(Object? row, List<int> key) {
  if (row
      case {
        'kind': 'theory_phase',
        'detail':
            {
              'phase': final String phase,
              'teachable': final List<Object?> pairs,
            } &&
            final Json detail,
      }
      when key.isNotEmpty && rowIsGenuine(row as Json, key)) {
    final modules = <(String, String)>{};
    for (final pair in pairs) {
      if (pair case [final String subject, final String module]) {
        modules.add((subject, module));
      } else {
        return null;
      }
    }
    // Only the theory phase lets a module be taught.
    final contradicts = phase != 'theory' && modules.isNotEmpty;
    if (!_phases.contains(phase) || contradicts) return null;
    final unit = detail['unit'];
    return (unit: unit is String ? unit : '', modules: modules);
  }
  return null;
}
