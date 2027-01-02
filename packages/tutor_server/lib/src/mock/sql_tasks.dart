/// The three SQL tasks of a mock.
///
/// The database grades them by their exact output. One of the drills may be
/// new: when the model or the database refuses it, a saved one is taken.
library;

import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/relay/sql_coach_handlers.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/store.dart';

/// What each task is about, as in the real test.
const _topics = [
  ['joins-null', 'group-having'],
  ['pivot'],
  ['dates', 'number-format'],
];
const _shownRows = 5;

/// Chooses the SQL tasks.
class SqlTasks {
  /// From the drills of [desk]; [warn] gets a line for the log.
  const new(this.desk, {required this.warn});

  /// The drills.
  final DrillDesk desk;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// Three tasks, and what to tell the learner. A drill in [seen] is taken only
  /// when there is no other. Without a [model] all three are saved ones.
  Future<({List<MockTask> tasks, List<String> notes})> pick(
    Random chance,
    Set<String> seen, {
    AskModel? model,
  }) async {
    final drills = [
      for (final meta in await desk.ask(desk.drills.list, needsDatabase: false))
        if (meta.kind == 'write') meta,
    ];
    final made = model == null
        ? null
        : await _written(model, _topics.last[chance.nextInt(2)]);
    final ids = [
      for (final topics in made == null ? _topics : _topics.take(2))
        _choose(drills, topics, seen, chance),
      ?made,
    ];
    return (
      tasks: [for (final (at, id) in ids.indexed) await _task(at + 1, id)],
      notes: [
        if (model != null && made == null)
          'No new SQL drill this time: all three are saved ones.',
      ],
    );
  }

  String _choose(
    List<DrillMeta> drills,
    List<String> topics,
    Set<String> seen,
    Random chance,
  ) {
    final all = [
      for (final meta in drills)
        if (topics.contains(meta.topic)) meta.id,
    ];
    final fresh = [
      for (final id in all)
        if (!seen.contains(id)) id,
    ];
    final pool = fresh.isEmpty ? all : fresh;
    return pool[chance.nextInt(pool.length)];
  }

  /// The id of a new drill on [topic]; null when it was refused.
  Future<String?> _written(AskModel model, String topic) async {
    try {
      final raw = await model(
        drillRules,
        'Topic: $topic\nDifficulty: medium\nExisting drills: write a new one.',
        drillForm,
      );
      final (spec, empty) = writtenDrill(raw, topic);
      if (empty.isNotEmpty) return null;
      return await desk.ask(() => desk.save(DrillSpec.fromJson(spec)));
    } on Object catch (error) {
      warn('no new SQL drill for a mock: $error');
      return null;
    }
  }

  Future<MockTask> _task(int number, String id) async {
    final drill = drillJson(
      await desk.ask(() => desk.drills.drill(id), id: id),
    );
    final rows = drill['expected_preview']! as List<Object?>;
    return (
      shown: {
        'id': 'sq$number',
        'section': 'sql',
        'title': 'SQL $number',
        'topic': (drill['meta']! as Json)['topic'],
        'prompt_md': _untitled(drill['task_md']! as String),
        'tables': drill['tables'],
        'sample': [...rows.take(_shownRows)],
      },
      key: {'id': 'sq$number', 'drill': id},
    );
  }
}

/// [text] without its title, which may name the tool.
String _untitled(String text) {
  final lines = pythonSplitLines(text.trimLeft());
  return lines.isNotEmpty && lines.first.startsWith('#')
      ? pythonStrip(lines.skip(1).join('\n'))
      : text;
}
