/// The result of each finished request, kept for 30 days.
///
/// `requests_done.jsonl` holds one on each line. A request that is found here
/// is answered with that result and never runs again, so there is no second
/// call to the model and no second credit, even after a crash lost the answer
/// or the database dropped its copy.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show RelayLog;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const double _keep = 30 * 24 * 3600.0;

/// The finished requests by id.
class DoneMap {
  /// Of [file]; what is older than 30 days at [now] is dropped from it.
  new(this.file, double now, {required this.log}) {
    final kept = <String>[];
    var isStale = false;
    final lines = file.existsSync()
        ? pythonSplitLines(file.readAsStringSync())
        : const <String>[];
    for (final line in lines) {
      final read = _read(line);
      if (read == null) log('WARNING', 'done map: a line was skipped');
      if (read == null || now - read.at > _keep) {
        isStale = true;
        continue;
      }
      _rows[read.id] = read.row;
      kept.add(line);
    }
    if (isStale) _rewrite(kept);
  }

  /// The lines.
  final File file;

  /// Takes a line for each that cannot be read.
  final RelayLog log;

  final Map<String, Json> _rows = {};

  void _rewrite(List<String> lines) =>
      File('${file.parent.path}/.${file.uri.pathSegments.last}.tmp')
        ..writeAsStringSync(lines.map((line) => '$line\n').join(), flush: true)
        ..renameSync(file.path);

  /// What is recorded for the request [id]; null when it did not finish.
  Json? operator [](String id) => _rows[id];

  /// Which device sent the request [id], for the bubbles of the learner.
  String? deviceOf(String id) {
    final device = textOr(_rows[id]?['dev']);
    return device.isEmpty ? null : device;
  }

  /// Records the [result] of the request [id]. It is on the disk when this
  /// returns; only then may the result be published.
  void add(
    String id, {
    required double at,
    required String device,
    required String kind,
    required Json result,
  }) {
    final row = {
      'rid': id,
      'at': at,
      'dev': device,
      'kind': kind,
      'result': result,
    };
    file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '${pythonJsonEncode(row)}\n',
        mode: FileMode.append,
        flush: true,
      );
    _rows[id] = row;
  }
}

({String id, double at, Json row})? _read(String line) {
  final Object? row;
  try {
    row = pythonJsonDecode(line);
  } on FormatException {
    return null; // the caller logs it
  }
  if (row is! Json || !row.containsKey('rid')) return null;
  final at = pythonFloatOf(row['at']);
  return at == null ? null : (id: pythonStrOf(row['rid']), at: at, row: row);
}
