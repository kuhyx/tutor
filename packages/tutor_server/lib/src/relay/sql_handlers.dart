/// The requests about SQL drills that ask no model.
library;

import 'package:focus_project/focus_project.dart';
import 'package:sql_drills/sql_drills.dart' show topics;
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/work_beat.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/sql/drill_view.dart';
import 'package:tutor_server/src/store.dart';

/// Counts an answer about SQL as work on the focus project in [projects].
Future<void> beatSql(FocusProjects projects, RequestContext context) =>
    beatWork(projects, context, 'sql_drills');

/// Serves `sql_list`, `sql_get`, `sql_run` and `sql_predict`.
class SqlHandlers {
  /// The drills of [desk]; an answer counts for [projects].
  const new(this.desk, this.projects);

  /// The drills.
  final DrillDesk desk;

  /// The focus projects.
  final FocusProjects projects;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {
    'sql_list': _list,
    'sql_get': _get,
    'sql_run': _run,
    'sql_predict': _predict,
  };

  Future<Json> _list(RequestContext context) async => {
    'drills': [
      for (final meta in await desk.ask(desk.drills.list, needsDatabase: false))
        metaJson(meta),
    ],
    'topics': topics,
  };

  Future<Json> _get(RequestContext context) async {
    final id = context.body['id']! as String;
    return drillJson(await desk.ask(() => desk.drills.drill(id), id: id));
  }

  Future<Json> _run(RequestContext context) async {
    final body = context.body;
    final (id, sql) = (body['id']! as String, body['sql']! as String);
    final got = await desk.ask(() => desk.run(id, sql), id: id);
    await beatSql(projects, context);
    return runJson(got);
  }

  Future<Json> _predict(RequestContext context) async {
    final id = context.body['id']! as String;
    final grid = [
      for (final row in context.body['grid']! as List<Object?>)
        (row! as List<Object?>).cast<String>(),
    ];
    final got = await desk.ask(
      () => desk.drills.checkPrediction(id, grid),
      id: id,
    );
    await beatSql(projects, context);
    return predictionJson(got);
  }
}
