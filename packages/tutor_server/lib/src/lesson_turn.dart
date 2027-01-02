/// One turn of a lesson: what is asked, and what its answer changes.
///
/// The answer may edit cards, show pictures, grade a check and end the card.
/// The clock hears of both messages, and the minutes that they filled are
/// paid. A call that fails leaves no message of the learner, and keeps the
/// notes for the next try: the page still has his text.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/app_change.dart';
import 'package:tutor_server/src/card_changes.dart';
import 'package:tutor_server/src/card_check.dart';
import 'package:tutor_server/src/card_edits.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/done_refusal.dart';
import 'package:tutor_server/src/gating.dart';
import 'package:tutor_server/src/lesson_pay.dart';
import 'package:tutor_server/src/live_lesson.dart';
import 'package:tutor_server/src/media.dart';
import 'package:tutor_server/src/picked.dart';
import 'package:tutor_server/src/primer.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/turn_prompt.dart';
import 'package:tutor_server/src/weak_model.dart';

/// Takes the turns of all lessons.
class LessonTurns {
  /// Edits cards of [all], shows [media], files [apps] and pays with [pay].
  const new(
    this.store,
    this.all, {
    required this.media,
    required this.apps,
    required this.pay,
  });

  /// Has the transcripts.
  final Store store;

  /// All subjects.
  final Curriculum all;

  /// Gets the pictures.
  final Media media;

  /// Files what should change in the app.
  final AppChanges apps;

  /// Pays the minutes.
  final LessonPay pay;

  double get _now => pay.clock.time;

  Json _tag(LiveLesson lesson) =>
      lesson.talk.isFollowUp ? {'follow_up': true} : const {};

  /// Asks [prompt], which has what the learner [said], if anything. [carried]
  /// are the lines of the session that this one replaces.
  ///
  /// Gives how the session leaves its card; null when it stays.
  Future<Leave?> take(
    LiveLesson lesson,
    String prompt, {
    String? said,
    String messageId = '',
    Delivery via = const Delivery(),
    List<Notice> carried = const [],
  }) async {
    final (:session, :talk, :card, :source) = lesson;
    reprime(talk, session.restarts);
    final saidAt = via.learnerAt(_now);
    final asked = turnPrompt(talk, prompt, device: via.device, said: said);
    if (said != null) {
      store.log(talk.sessionId, {
        'type': 'learner',
        'text': said,
        'note': asked.note,
        't': saidAt,
        'msg_id': messageId,
        'device': via.device.name,
        ..._tag(lesson),
      });
    }
    final work = (source: source, card: card, talk: talk, store: store);
    final draft = await settle(
      session,
      work,
      asked.text,
      isTap: asked.isTap,
      warn: all.warn,
    );
    talk.notes = [];
    talk.resumed.note = '';
    if (said != null) {
      talk.messages.add(
        learnerMessage(said, isPhone: via.device == Device.phone),
      );
    }
    final message = pageMessage(draft.turn);
    if (draft.steps.isNotEmpty) message['trace'] = draft.steps;
    final gone = await _edit(lesson, draft.turn, message, carried);
    final settled = gone != null && gone.isHeld
        ? (turn: draft.turn.keptOpen(), steps: draft.steps, need: draft.need)
        : draft;
    await media.attach(
      (session: session, talk: talk, store: store),
      settled.turn,
      message,
    );
    // Only now: the time of the pictures is not that of the next reply.
    final at = _now;
    if (said != null) {
      talk.clock.userReply(saidAt, said, isLowEffort: settled.turn.isLowEffort);
    }
    talk.clock.tutorMessage(at);
    await _show(lesson, settled, at, message, isTap: asked.isTap);
    return gone;
  }

  Future<Leave?> _edit(
    LiveLesson lesson,
    TutorTurn turn,
    Json message,
    List<Notice> carried,
  ) async {
    final talk = lesson.talk;
    final notices = [...carried];
    void refused(List<String> refusals) {
      if (refusals.isNotEmpty) {
        talk.notes.add('$refusedEdits${refusals.join('; ')}');
      }
    }

    final refusals = <String>[];
    final edits = <CardEdit>[];
    for (final edit in turn.cardEdits) {
      if (edit.op == appOp) {
        _ask(lesson, edit, notices, refusals);
      } else {
        edits.add(withDrawingOf(turn, edit));
      }
    }
    refused(refusals);
    Leave? gone;
    if (edits.isNotEmpty) {
      final done = await CardChanges(
        all,
        lesson.source.subject,
        talk.cardId,
        opens: (card) =>
            lesson.source.pick(card, opened: lesson.card.topic.stem),
      ).apply(edits);
      notices.addAll(done.notices);
      refused(done.refusals);
      gone = done.leave;
    }
    if (notices.isNotEmpty) {
      message['notices'] = [for (final one in notices) one.text];
      message['notice_kinds'] = [for (final one in notices) one.kind.wire];
    }
    return gone;
  }

  void _ask(
    LiveLesson lesson,
    CardEdit edit,
    List<Notice> notices,
    List<String> refusals,
  ) {
    final talk = lesson.talk;
    final last = talk.messages
        .where((one) => one['role'] == 'learner')
        .lastOrNull;
    void refused(String why) {
      all.warn('app request refused: $why');
      refusals.add('app: $why');
    }

    try {
      final text = apps.request((
        text: edit.text,
        reason: edit.reason,
        learner: textOr(last?['text']),
        session: talk.sessionId,
        subject: lesson.source.subject,
        card: talk.cardId,
      ));
      notices.add((text: text, kind: NoticeKind.appChange));
    } on RequestError catch (error) {
      refused(error.message);
    } on IOException catch (error) {
      refused('$error');
    }
  }

  /// Grades, shows, logs and pays the [settled] turn.
  Future<void> _show(
    LiveLesson lesson,
    Settled settled,
    double at,
    Json message, {
    required bool isTap,
  }) async {
    final (:session, :talk, :card, :source) = lesson;
    final turn = settled.turn;
    final logged = {...turn.fields};
    final backend = session.backend;
    final need = lateNeed(
      (source: source, card: card, talk: talk, store: store),
      settled,
      logged,
      message,
      isTap: isTap,
    );
    if (backend.isWeak) {
      final repairs = repairWeak(logged, message, talk.check);
      if (repairs.isNotEmpty) logged['weak_repairs'] = repairs;
    }
    if (isTap) {
      if (refuseTap(logged, message, talk.check)) talk.notes.add(tapRefused);
    } else if (endOnPass(logged, message, talk.check)) {
      talk.notes.add(askDropped);
    }
    // A third try of a check is never shown.
    if (!talk.applyChecks(logged, at)) message['check'] = null;
    final mastered = logged['concepts_mastered'];
    if (!turn.isLowEffort && pythonTruthOf(mastered)) {
      final names = [
        for (final name in mastered! as List<Object?>)
          if (pythonStrip(name! as String) case final name when name.isNotEmpty)
            pythonLower(name),
      ];
      message['mastered_new'] = source.master(names, card.id, talk.sessionId);
    }
    if (need.isNotEmpty) {
      logged['card_done'] = false;
      logged['card_done_refused'] = need;
      talk.notes.add(refusedNote(card, need));
    } else if (wantsEnd(turn, talk, isTap: isTap)) {
      if (mayEnd(backend, talk.check)) {
        talk.markCardDone();
        endCard(
          source,
          card.id,
          talk.sessionId,
          logged,
          isLocal: backend == Backend.local,
        );
        message['card_done'] = true;
      } else {
        logged['card_done'] = false;
        logged['card_done_weak'] = true;
      }
    }
    talk.messages.add(message);
    store.log(talk.sessionId, {
      'type': 'tutor',
      'turn': logged,
      'ui': message,
      't': at,
      'backend': backend.name,
      ..._tag(lesson),
    });
    await pay.record(lesson, talk.clock.readyBlocks());
  }
}
