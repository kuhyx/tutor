// Fails when a logic file (lib/ minus lib/ui/ and main.dart) has an uncovered
// line that is not explicitly exempted.
//
// `flutter test --coverage` ignores `// coverage:ignore-*` markers entirely;
// they are a convention the reader of lcov.info must implement. This one
// honours ignore-file, ignore-start/-end, and ignore-line on the line itself
// or on the comment lines directly above it.
//
// The input may hold several records for one file (the CI shards' lcov files
// concatenated, or several paths given): a line counts as covered when ANY
// record hits it, so no `lcov -a` merge is needed first.
//
// Usage (from app/): fvm flutter test --coverage &&
//   dart run tool/check_coverage.dart [coverage/lcov.info ...]
import 'dart:io';

void main(List<String> args) {
  final paths = args.isEmpty ? const ['coverage/lcov.info'] : args;
  final lcov = [for (final p in paths) File(p).readAsStringSync()].join('\n');
  final gaps = uncovered(lcov, (p) {
    final f = File(p);
    return f.existsSync() ? f.readAsLinesSync() : const <String>[];
  });
  for (final entry in gaps.entries) {
    stdout.writeln('${entry.key}: ${entry.value.join(',')}');
  }
  stdout.writeln(gaps.isEmpty ? 'coverage: 100% of logic lines' : 'GAPS');
  exitCode = gaps.isEmpty ? 0 : 1;
}

/// Whether [path] is held to 100%. Generated gen-l10n output is not: its
/// strings are exercised through the UI and its locale-lookup throw is
/// generator boilerplate.
bool isLogic(String path) =>
    path.startsWith('lib/') &&
    !path.startsWith('lib/ui/') &&
    !path.startsWith('lib/l10n/gen/') &&
    path != 'lib/main.dart';

/// Uncovered, non-exempt line numbers per logic file. A file's records are
/// unioned: a line is uncovered only when no record hits it.
Map<String, List<int>> uncovered(
  String lcov,
  List<String> Function(String path) readLines,
) {
  final hit = <String, Map<int, bool>>{};
  Map<int, bool>? lines;
  for (final line in lcov.split('\n')) {
    if (line.startsWith('SF:')) {
      lines = hit.putIfAbsent(line.substring(3), () => <int, bool>{});
    } else if (line.startsWith('DA:') && lines != null) {
      final parts = line.substring(3).split(',');
      final n = int.parse(parts[0]);
      lines[n] = (lines[n] ?? false) || parts[1] != '0';
    } else if (line == 'end_of_record') {
      lines = null;
    }
  }
  final out = <String, List<int>>{};
  for (final MapEntry(key: file, value: record) in hit.entries) {
    if (!isLogic(file)) continue;
    final missed = [
      for (final e in record.entries)
        if (!e.value) e.key,
    ]..sort();
    final keep = _exempt(readLines(file), missed);
    if (keep.isNotEmpty) out[file] = keep;
  }
  return out;
}

List<int> _exempt(List<String> src, List<int> missed) {
  if (src.any((l) => l.contains('coverage:ignore-file'))) return const [];
  final ignored = <int>{};
  var inBlock = false;
  for (var i = 0; i < src.length; i++) {
    if (src[i].contains('coverage:ignore-start')) inBlock = true;
    if (inBlock) ignored.add(i + 1);
    if (src[i].contains('coverage:ignore-end')) inBlock = false;
  }
  bool lineIgnored(int n) {
    if (n > src.length) return false;
    if (src[n - 1].contains('coverage:ignore-line')) return true;
    for (var i = n - 2; i >= 0 && src[i].trim().startsWith('//'); i--) {
      if (src[i].contains('coverage:ignore-line')) return true;
    }
    return false;
  }

  return [
    for (final n in missed)
      if (!ignored.contains(n) && !lineIgnored(n)) n,
  ];
}
