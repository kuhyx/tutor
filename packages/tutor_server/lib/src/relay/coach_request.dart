/// What each request about a talk with the coach needs.
library;

import 'dart:io';

import 'package:focus_project/focus_project.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/coach/coach_talk.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/work_beat.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

/// One request to the coach.
class CoachRequest {
  /// The one of [context].
  new(this.context, this.coach, this.projects);

  /// The request.
  final RequestContext context;

  /// The coach.
  final Coach coach;

  /// The focus projects.
  final FocusProjects projects;

  /// The coach with the model of this worker.
  late final CoachTalk talk = CoachTalk(
    coach,
    context.engine.all.models.orLocal,
    warn: warn,
  );

  /// The talks.
  late final StateFiles files = StateFiles(
    Directory('${context.engine.store.root.path}/lc_sessions'),
    warn: warn,
    mostSaid: mostCoachSaid,
  );

  /// What he sent.
  Json get body => context.body;

  /// The id of the talk in the request.
  String get id => body['lc_id']! as String;

  /// The time now.
  int get ms => (context.parts.now() * 1000).truncate();

  /// Writes a line to the log.
  void warn(String line) => context.parts.log('WARNING', line);

  /// The talk in the request.
  Json get state => needTalk(files, id);

  /// Writes [state] back.
  void save(String id, Json state) => files.write(id, state, ms);

  /// Counts the request as work.
  Future<void> beat() => beatWork(projects, context, 'tutor');
}
