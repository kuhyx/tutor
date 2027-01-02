/// What the SQL practice needs of the drills and of their database.
library;

import 'dart:async';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:sql_drills/sql_drills.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/sql/card_spec.dart';

// An empty schema is no SQL.
const _noTables = 'SELECT 1;';

/// The drills of this user and the MySQL that grades them.
class DrillDesk {
  /// Of [drills].
  const new(this.drills);

  /// Where the drills are.
  final SqlDrills drills;

  /// Starts the database, unless it runs.
  Future<void> start() => drills.engine(.mysql).ensureRunning();

  /// Grades [sql] as the answer to the drill [id].
  Future<RunResult> run(String id, String sql) => drills.run(id, sql);

  /// Checks a new drill with the database and saves it; gives its id.
  Future<String> save(DrillSpec spec) => drills.save(spec);

  /// What [query] gives on new tables, which [schema] makes. An error of MySQL
  /// is a result too, as a card may teach it.
  Future<Outcome> query(String schema, String query) async {
    await start();
    final done = await drills
        .engine(.mysql)
        .sandbox(
          schema.isEmpty ? _noTables : schema,
          (box) => box.query(query),
        );
    return (isOk: done.ok, rows: done.rows, code: done.code);
  }

  /// Runs [sql] on each example of the LeetCode [statement].
  Future<List<RunResult>> problem(
    String statement,
    String sql,
    Dialect dialect,
  ) async {
    await drills.engine(dialect).ensureRunning();
    return await drills.runProblem(statement, sql, dialect: dialect);
  }

  /// Gives what [act] gives, with the database started first if it
  /// [needsDatabase]. What fails is an error for the app, which may ask again;
  /// [id] is the drill that it asked for.
  Future<T> ask<T>(
    FutureOr<T> Function() act, {
    String? id,
    bool needsDatabase = true,
  }) async {
    try {
      if (needsDatabase) await start();
      return await act();
    } on UnknownDrillError catch (error, trace) {
      Error.throwWithStackTrace(
        id == null
            ? _engineFailed(error)
            : RequestError(.badRequest, 'unknown drill ${pythonReprOf(id)}'),
        trace,
      );
    } on DrillKindError catch (error, trace) {
      Error.throwWithStackTrace(
        RequestError(.badRequest, error.message),
        trace,
      );
    } on EngineError catch (error, trace) {
      Error.throwWithStackTrace(_engineFailed(error), trace);
    } on BrokenDrillError catch (error, trace) {
      Error.throwWithStackTrace(_engineFailed(error), trace);
    } on ProblemUnavailableError catch (error, trace) {
      Error.throwWithStackTrace(_engineFailed(error), trace);
    } on IOException catch (error, trace) {
      Error.throwWithStackTrace(_engineFailed(error), trace);
    } on TimeoutException catch (error, trace) {
      Error.throwWithStackTrace(_engineFailed(error), trace);
    }
  }
}

RequestError _engineFailed(Object error) =>
    RequestError(.workerError, 'SQL engine failed: $error', mayRetry: true);
