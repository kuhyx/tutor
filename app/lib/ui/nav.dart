/// Opening screens, and the route strings fixture builds and deep links use
/// (`/plan/<subject>`, `/session`, `/history`, `/history/<sid>`,
/// `/progress`, `/stats`, `/focus`, `/editor[/<subject>]`, `/review`, `/drill`,
/// `/report`, `/sql`, `/coach`, `/mock`, `/read[/<subject>]`;
/// `/focus?start=1` also starts the focus timer if it is not running;
/// `/session/continue` opens the Session and asks for the open session;
/// `/learn/<subject>/<module>`, the LeetCode lock's learn button, teaches
/// that module, else shows the subject's plan: [openLearn];
/// `/review/<subject>/<module>`, the lock's review of a module: that
/// module's review, else the subject's plan: [openModuleReview];
/// `/rework/<subject>/<module>/<slug>`, the lock's `?`: [openRework];
/// `/practice/<subject>/<module>`, a module's practice: [openPractice]).
library;

import 'package:flutter/material.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/drill/drill_models.dart';
import 'package:tutor/mock/mock_entry.dart';
import 'package:tutor/progress/card_progress.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/session/session_entry.dart';
import 'package:tutor/ui/coach/coach_picker.dart';
import 'package:tutor/ui/coach/rework_screen.dart';
import 'package:tutor/ui/editor_screen.dart';
import 'package:tutor/ui/focus_screen.dart';
import 'package:tutor/ui/history_screen.dart';
import 'package:tutor/ui/nav_module_review.dart';
import 'package:tutor/ui/nav_read.dart';
import 'package:tutor/ui/plan_screen.dart';
import 'package:tutor/ui/practice/practice_screen.dart';
import 'package:tutor/ui/progress_screen.dart';
import 'package:tutor/ui/report_dialog.dart';
import 'package:tutor/ui/review_screen.dart';
import 'package:tutor/ui/session/session_screen.dart';
import 'package:tutor/ui/sql/sql_screen.dart';
import 'package:tutor/ui/stats_screen.dart';
import 'package:tutor/ui/transcript_screen.dart';
import 'package:tutor/ui/unlock_screen.dart';

Future<void> _push(
  BuildContext context,
  Widget screen, {
  bool replace = false,
}) {
  final route = MaterialPageRoute<void>(builder: (_) => screen);
  final nav = Navigator.of(context);
  return replace ? nav.pushReplacement(route) : nav.push(route);
}

/// Opens the Session (the live one, or Start); [entry] (Home) keeps it on
/// one subject and may first ask for that subject's open session.
Future<void> openSession(
  BuildContext context,
  TutorServices s, {
  SessionEntry? entry,
  bool replace = false,
}) => _push(
  context,
  SessionScreen(
    services: s,
    subject: entry?.subject,
    resume: entry?.resume ?? false,
  ),
  replace: replace,
);

/// Opens [subject]'s plan.
Future<void> openPlan(
  BuildContext context,
  TutorServices s,
  String subject, {
  bool replace = false,
}) => _push(
  context,
  PlanScreen(services: s, subject: subject),
  replace: replace,
);

/// The worker's "not this module" answers to a C4 start ([openLearn]);
/// anything else (a cap, an outage) stays on the Session.
bool learnRefused(RelayStatus status) =>
    status is RelayFailed &&
    const {
      'no_card_left',
      'locked',
      'unknown_card',
      'bad_request',
    }.contains(status.code);

/// Opens a session on [module] of [subject] (C4): its live or open session,
/// else its next untaught card. The worker's refusal (C3 does not let the
/// tutor teach it now, no cards yet, unknown module) replaces it with the
/// subject's plan (`SessionScreen.module`). An unknown subject stays Home.
Future<void> openLearn(
  BuildContext context,
  TutorServices s,
  String subject,
  String module,
) async {
  final data = await s.catalog.fetch(subject);
  if (data == null || !context.mounted) return;
  await _push(
    context,
    SessionScreen(services: s, subject: subject, module: module),
  );
}

/// Opens the focus project screen; [autoStart] starts a stopped timer.
Future<void> openFocus(
  BuildContext context,
  TutorServices s, {
  bool autoStart = false,
}) => _push(context, FocusScreen(services: s, autoStart: autoStart));

/// Opens SQL practice.
Future<void> openSql(BuildContext context, TutorServices s) =>
    _push(context, SqlPracticeScreen(services: s));

/// Opens the problem coach.
Future<void> openCoach(BuildContext context, TutorServices s) =>
    _push(context, CoachPickerScreen(services: s));

/// Opens History.
Future<void> openHistory(BuildContext context, TutorServices s) =>
    _push(context, HistoryScreen(services: s));

/// Opens a past session.
Future<void> openTranscript(
  BuildContext context,
  TutorServices s,
  String sid,
) => _push(context, TranscriptScreen(services: s, sid: sid));

/// Opens Progress.
Future<void> openProgress(BuildContext context, TutorServices s) =>
    _push(context, ProgressScreen(services: s));

/// Opens Stats (Anki's statistics).
Future<void> openStats(BuildContext context, TutorServices s) =>
    _push(context, StatsScreen(services: s));

/// Opens the Unlock forecast.
Future<void> openUnlock(BuildContext context, TutorServices s) =>
    _push(context, UnlockScreen(services: s));

/// Opens the card editor.
Future<void> openEditor(
  BuildContext context,
  TutorServices s, {
  String? subject,
  String? card,
}) => _push(context, EditorScreen(services: s, subject: subject, card: card));

/// Opens the module gate's review; true once every card was passed (false:
/// left early).
Future<bool> openGateReview(
  BuildContext context,
  TutorServices s,
  GateReview gate,
) async {
  final route = MaterialPageRoute<bool>(
    builder: (_) => ReviewScreen(services: s, gate: gate),
  );
  return await Navigator.of(context).push(route) ?? false;
}

/// Opens Review; [drill] starts in Drill mode (pick-an-answer, no model),
/// with [unavailable] as the "Claude limit" banner; [module] reviews that
/// module's taught cards instead of the due queue (with [dueOnly]: only the
/// module's cards in the due queue); [subject] (titled
/// [subjectTitle]) keeps the due queue to that subject; [retained] to the
/// finished subjects' due cards (the retained gate).
Future<void> openReview(
  BuildContext context,
  TutorServices s, {
  bool drill = false,
  Unavailable? unavailable,
  ModuleRef? module,
  bool dueOnly = false,
  String? subject,
  String? subjectTitle,
  bool retained = false,
  bool replace = false,
}) => _push(
  context,
  ReviewScreen(
    services: s,
    drill: drill,
    unavailable: unavailable,
    module: module,
    dueOnly: dueOnly,
    subject: subject,
    subjectTitle: subjectTitle,
    retained: retained,
  ),
  replace: replace,
);

/// Shows "Report a problem".
Future<void> showReport(
  BuildContext context,
  TutorServices s, {
  required String route,
  String? session,
  String? msg,
  String? preview,
}) => showDialog<void>(
  context: context,
  builder: (_) => ReportDialog(
    sender: s.feedback,
    route: route,
    session: session,
    msg: msg,
    preview: preview,
  ),
);

/// Opens [route] (see the library doc); unknown routes do nothing.
Future<void> openRoute(BuildContext context, TutorServices s, String route) {
  final uri = Uri.parse(route);
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  final arg = parts.length > 1 ? parts[1] : null;
  return switch (parts.firstOrNull) {
    'plan' when arg != null => openPlan(context, s, arg),
    'learn' when parts.length == 3 => openLearn(context, s, parts[1], parts[2]),
    'review' when parts.length == 3 => openModuleReview(
      context,
      s,
      parts[1],
      parts[2],
    ),
    'rework' when parts.length == 4 => openRework(
      context,
      s,
      parts[1],
      parts[2],
      parts[3],
    ),
    'edit' when parts.length == 3 => openEditor(
      context,
      s,
      subject: parts[1],
      card: parts[2],
    ),
    'practice' when parts.length == 3 => openPractice(
      context,
      s,
      parts[1],
      parts[2],
    ),
    'session' when arg == 'continue' => openSession(
      context,
      s,
      entry: const SessionEntry(kind: SessionKind.resume, resume: true),
    ),
    'session' => openSession(context, s),
    'focus' => openFocus(
      context,
      s,
      autoStart: uri.queryParameters['start'] == '1',
    ),
    'sql' => openSql(context, s),
    'coach' => openCoach(context, s),
    'mock' => openMock(context, s),
    'history' when arg != null => openTranscript(context, s, arg),
    'history' => openHistory(context, s),
    'progress' => openProgress(context, s),
    'stats' => openStats(context, s),
    'unlock' => openUnlock(context, s),
    'editor' => openEditor(context, s, subject: arg),
    'review' => openReview(context, s),
    'drill' => openReview(context, s, drill: true),
    'read' => openRead(context, s, subject: arg),
    'report' => showReport(context, s, route: '/'),
    _ => Future<void>.value(),
  };
}
