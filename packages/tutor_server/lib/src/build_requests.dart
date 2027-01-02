/// The requests of the app that change subjects: from the kind to the work.
library;

import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_undo.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_requests.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_archive.dart';
import 'package:tutor_server/src/write_ahead.dart';

/// Does what a request asks in its body; gives the data of the answer.
typedef BuildRequest = Future<Json> Function(Json body);

/// The work of each kind of request, on the subjects of [all].
Map<String, BuildRequest> buildRequestsOf(Curriculum all) {
  final plans = PlanRequests(all);
  final editor = CardEditor(all);
  final undo = CardUndo(editor);
  return {
    'subject_new': plans.create,
    'plan_revise': plans.revise,
    'plan_edit': (body) async => plans.edit(body),
    'plan_approve': (body) async => plans.approve(body),
    'subject_finish': plans.finish,
    'card_edit': editor.edit,
    'card_restore': (body) async => undo.restore(body),
    'card_remove': (body) async => undo.remove(body),
    'module_pregenerate': (body) async => writeAhead(all, body),
    'subject_archive': (body) async => archiveSubject(all, body),
    'subject_unarchive': (body) async =>
        archiveSubject(all, body, isHidden: false),
  };
}
