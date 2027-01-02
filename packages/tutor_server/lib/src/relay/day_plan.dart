/// The plan of one day: `plan/<day>.json` in the data folder, which is written
/// on this PC and only ticked here.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show RelayLog;
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

const _kinds = {'coach', 'sql_lesson', 'sql_drill', 'cards', 'mock', 'note'};

/// One plan.
class DayPlan {
  new _(this._file, this._raw);

  /// That of [day] in the data folder [root]; an empty one when nobody wrote
  /// it, or when it cannot be read, of which [log] is told.
  factory of(Directory root, String day, RelayLog log) {
    final file = File('${root.path}/plan/$day.json');
    try {
      final raw = readJson(file);
      return DayPlan._(file, raw is Json ? raw : {});
    } on FileSystemException catch (error) {
      log('WARNING', 'the plan of $day is not readable: $error');
    } on FormatException catch (error) {
      log('WARNING', 'the plan of $day is not readable: $error');
    }
    return DayPlan._(file, {});
  }

  final File _file;
  Json _raw;

  /// Its steps of a known kind.
  late final List<Json> steps = switch (_raw['steps']) {
    final List<Object?> all => [
      for (final step in all)
        if (step case {'id': String(), 'kind': final String kind}
            when _kinds.contains(kind))
          step as Json,
    ],
    _ => const [],
  };

  /// The ids of the steps that are done.
  List<String> get done => switch (_raw['done']) {
    final List<Object?> ids => ids.whereType<String>().toList(),
    _ => const [],
  };

  /// Ticks the steps [ids] for good.
  void tick(List<String> ids) {
    _raw = {
      ..._raw,
      'done': [...done, ...ids],
    };
    final path = _file.path;
    File('${path.substring(0, path.length - 5)}.tmp')
      ..writeAsStringSync(pythonJsonEncode(_raw, ascii: false, indent: 1))
      ..renameSync(path);
  }
}
