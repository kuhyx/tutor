/// Counts an answer of the learner as work on a focus project.
library;

import 'package:focus_project/focus_project.dart';
import 'package:tutor_server/src/relay/request_context.dart';

/// Tells [projects] that he worked in [app] when he sent the request. What
/// fails is told only.
Future<void> beatWork(
  FocusProjects projects,
  RequestContext context,
  String app,
) async {
  try {
    await projects.recordActivity(
      app,
      'heartbeat',
      at: DateTime.fromMicrosecondsSinceEpoch((context.activeAt * 1e6).round()),
    );
  } on Object catch (error) {
    context.parts.log('WARNING', '$app heartbeat skipped: $error');
  }
}
