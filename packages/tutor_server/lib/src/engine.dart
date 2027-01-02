/// The engine of the lessons: one at a time, for one learner.
///
/// One card, one session. When the tutor ends the card the page offers the
/// next one, which is a new session, or the end of this one. An ended session
/// is never resumed, but it may be opened again for questions about its card;
/// those go on in the same transcript, and the card stays done.
library;

import 'dart:io';
import 'dart:math';

import 'package:tutor_server/src/app_change.dart';
import 'package:tutor_server/src/card_changes.dart';
import 'package:tutor_server/src/card_check.dart';
import 'package:tutor_server/src/card_source.dart' show CardSource, sourceFor;
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/gating.dart';
import 'package:tutor_server/src/leftover.dart';
import 'package:tutor_server/src/lesson_pay.dart';
import 'package:tutor_server/src/lesson_prompt.dart';
import 'package:tutor_server/src/lesson_state.dart';
import 'package:tutor_server/src/lesson_turn.dart';
import 'package:tutor_server/src/live_lesson.dart';
import 'package:tutor_server/src/media.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/primer.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart' show bad;
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/session_gate.dart';
import 'package:tutor_server/src/session_history.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/struggle.dart';
import 'package:tutor_server/src/transcript_start.dart';
import 'package:tutor_server/src/unit_credit.dart';
import 'package:tutor_server/src/weak_model.dart';

const _reopened =
    '[app] This session had ended; the learner reopened it to ask follow-up '
    'questions, so you are a fresh process.';

const _cannotGoOn = RequestError(
  .badRequest,
  'this session cannot be continued (stopped, or its card is gone)',
);

/// Starts a session of the model with a system prompt.
typedef OpenSession = TutorSession Function(String systemPrompt);

/// One lesson at a time.
class Engine {
  /// Teaches the cards of [all], whose clock must be [clock]. The deck of the
  /// first subject may still be in the folder [repo].
  new(
    this.store,
    this.all,
    this.repo, {
    required this.clock,
    required UnitCredit credit,
    required Media media,
    required AppChanges apps,
    required this.rework,
    required this.openSession,
    this.isSimulated = false,
    Random? random,
  }) : _random = random ?? Random.secure() {
    pay = LessonPay(store, credit, clock, sourceOf: sourceOf, warn: all.warn);
    _turns = LessonTurns(store, all, media: media, apps: apps, pay: pay);
  }

  /// Has the transcripts.
  final Store store;

  /// All subjects.
  final Curriculum all;

  /// The folder of this repo.
  final Directory repo;

  /// The time.
  final LessonClock clock;

  /// What he did on a problem before.
  final ReworkHistory rework;

  /// Starts the model.
  final OpenSession openSession;

  /// Whether a reply may move the clock ahead.
  final bool isSimulated;

  /// Pays the lessons.
  late final LessonPay pay;

  late final LessonTurns _turns;
  final Random _random;
  final _queue = OneByOne();
  CardSource? _source;
  LiveLesson? _live;

  /// The subject that he is in.
  CardSource get source => _source ??= sourceFor(store, all, repo);

  /// The lesson that runs; null for none.
  LiveLesson? get live => _live;

  /// Each card, and what still locks it.
  List<Json> cards() =>
      deckListing(source.cards(), source.done().keys.toSet(), source.waived());

  /// The cards of [subject]; none named: where he is.
  CardSource sourceOf(String? subject) =>
      subject == null || subject.isEmpty || subject == source.subject
      ? source
      : sourceFor(store, all, repo, subject);

  CardSource _sourceIn(File transcript) {
    try {
      return sourceOf(transcriptSubject(transcript, warn: all.warn));
    } on RequestError catch (error) {
      all.warn('resume: $error; staying on ${source.subject}');
      return source;
    }
  }

  LiveLesson _needLive() =>
      _live ?? (throw const RequestError(.notLive, 'no session started'));

  String _prompt(CardSource source, DeckCard card, Struggle? struggle) =>
      lessonPrompt(
        source,
        card,
        rework: rework,
        warn: all.warn,
        struggle: struggle,
      );

  /// Starts a session on [card], or on the next one of [subject].
  ///
  /// An unknown or a locked card is refused before the live session is left.
  /// [isStruggling] asks for help on a card that he was taught.
  Future<Json> start({
    String? card,
    String? subject,
    Device device = .desktop,
    bool isStruggling = false,
    List<Notice> notices = const [],
  }) => _queue.run(() async {
    await _open(
      sourceOf(subject),
      card,
      device,
      isStruggling: isStruggling,
      carried: notices,
    );
    return state();
  });

  Future<void> _open(
    CardSource source,
    String? wanted,
    Device device, {
    bool isStruggling = false,
    List<Notice> carried = const [],
  }) async {
    final (card, struggle) = openCard(
      source,
      wanted,
      isStruggling: isStruggling,
    );
    _source = source;
    await _live?.session.close();
    final id = newSessionId(clock, _random);
    final carryIn = Leftover(
      store,
      warn: all.warn,
    ).seed(clock.today, source.subject);
    final lesson = (
      session: openSession(_prompt(source, card, struggle)),
      talk: Conversation(
        sessionId: id,
        cardId: card.id,
        clock: EngagementClock(carryIn: carryIn),
      ),
      card: card,
      source: source,
    );
    _live = lesson;
    store.log(id, {
      'type': 'start',
      'card': card.id,
      'carry_in': carryIn,
      'subject': source.subject,
      if (struggle != null) 'struggle': true,
      'device': device.name,
    });
    await _turns.take(
      lesson,
      'Begin the session.',
      via: Delivery(device: device),
      carried: carried,
    );
  }

  /// The learner says [text]. A [messageId] that was answered is not asked
  /// again. In a simulation [ahead] seconds pass first.
  Future<Json> reply(
    String text, {
    double ahead = 0,
    String messageId = '',
    Delivery via = const Delivery(),
  }) => _queue.run(() async {
    final lesson = _needLive();
    final talk = lesson.talk;
    if (messageId.isNotEmpty && messageId == talk.resumed.answeredId) {
      return state();
    }
    refuseLive(lesson.source, talk.cardId);
    if (isSimulated) clock.skip(ahead);
    if (talk.isCardDone) talk.resumed.isFollowUp = true;
    final gone = await _turns.take(
      lesson,
      text,
      said: text,
      messageId: messageId,
      via: via,
    );
    talk.resumed.answeredId = messageId;
    if (gone != null) await _leaveCard(lesson, gone, via.device);
    return state();
  });

  /// Leaves the card that an edit took away. With no card left the session
  /// ends and the refusal of the pick is thrown. After the end of the card
  /// nothing new is pushed.
  Future<void> _leaveCard(LiveLesson lesson, Leave gone, Device device) async {
    final talk = lesson.talk;
    if (talk.isFollowUp && gone.to.isEmpty) {
      await _end();
      return;
    }
    final DeckCard next;
    try {
      next = cardAfter(lesson, gone, warn: all.warn);
    } on RequestError catch (error) {
      all.warn('removed the live card; no next card: $error');
      await _end();
      rethrow;
    }
    store
      ..log(talk.sessionId, {'type': 'next_card', 'card': next.id})
      ..log(talk.sessionId, {'type': 'stop'});
    await _open(lesson.source, next.id, device, carried: [gone.notice]);
  }

  Future<void> _end() async {
    if (_live case final lesson?) {
      store.log(lesson.talk.sessionId, {'type': 'stop'});
    }
    await close();
  }

  /// Ends the live session for good.
  Future<Json> stop() => _queue.run(() async {
    await _end();
    return state();
  });

  /// Stops the model and forgets the live session, which is not ended: another
  /// device or the next run of the server may go on with it.
  Future<void> close() async {
    final session = _live?.session;
    _live = null;
    await session?.close();
  }

  /// Ends this session and starts one on the next card.
  Future<Json> nextCard({Device device = .desktop}) async {
    final next = await _queue.run(() async {
      final (:source, :card, :talk, session: _) = _needLive();
      // Throws before anything changes.
      final next = source.pick(null, skip: card.id);
      store
        ..log(talk.sessionId, {'type': 'next_card', 'card': next.id})
        ..log(talk.sessionId, {'type': 'stop'});
      return next;
    });
    return await start(card: next.id, device: device);
  }

  /// Makes the session in [transcript] live again; false when it cannot be.
  /// The model gets the talk so far with the next message.
  Future<bool> _resume(File transcript, {String head = restartedHead}) async {
    final replay = SessionReplay.of(transcript, warn: all.warn);
    if (replay == null) return false;
    final talk = replay.conversation;
    final source = _sourceIn(transcript);
    final card = source
        .cards()
        .where((one) => one.id == talk.cardId)
        .firstOrNull;
    if (card == null ||
        talk.isStopped ||
        (replay.phone?.isTeaching ?? false) ||
        isRefused(source, card.id)) {
      return false;
    }
    // The transcripts of today may have been paid after these receipts.
    pay.sawToday(receiptMinutesToday(talk.receipts));
    final struggle = resumedStruggle(source, card.id, transcript);
    talk.resumed.note = primer(talk.messages, head: head);
    final (now, pendingAt) = (clock.time, replay.pendingAt);
    talk.clock.serverRestarted(now, pendingAt: pendingAt);
    final lesson = (
      session: openSession(_prompt(source, card, struggle)),
      talk: talk,
      card: card,
      source: source,
    );
    _source = source;
    _live = lesson;
    store.log(talk.sessionId, {
      'type': 'resume',
      't': now,
      'pending_at': pendingAt,
    });
    await pay.record(lesson, replay.units);
    return true;
  }

  /// Goes on with the session in [transcript]. The live one is left, not
  /// ended.
  Future<Json> resume(File transcript) => _queue.run(() async {
    final old = _live?.session;
    holdResume(_sourceIn(transcript), transcript, warn: all.warn);
    if (!await _resume(transcript)) throw _cannotGoOn;
    await old?.close();
    return state();
  });

  /// After a restart: goes on with the newest session of today, if it is open.
  Future<bool> resumeLatest() => _queue.run(() async {
    final file = latestTranscript(store.sessions, clock.today, warn: all.warn);
    if (file == null ||
        all.archived().contains(transcriptSubject(file, warn: all.warn))) {
      return false;
    }
    return await _resume(file);
  });

  /// The open session of [source] in the transcripts.
  File? openIn(CardSource source) {
    final found = openTranscript(
      store,
      source.subject,
      done: source.done(),
      warn: all.warn,
    );
    final replay = found == null
        ? null
        : SessionReplay.of(found, warn: all.warn);
    return replay != null && isRefused(source, replay.conversation.cardId)
        ? null
        : found;
  }

  /// Makes the open session of [subject] live; false when it has none.
  Future<bool> continueSubject(String? subject) async {
    final source = sourceOf(subject);
    if (all.archived().contains(source.subject)) return false;
    if (_live != null && source.subject == this.source.subject) return true;
    final found = openIn(source);
    if (found != null) await resume(found);
    return found != null;
  }

  /// Opens the ended session in [transcript] for questions about its card.
  Future<Json> openFollowUp(File transcript) => _queue.run(() async {
    final name = transcript.uri.pathSegments.last;
    final id = name.replaceFirst(RegExp(r'\.jsonl$'), '');
    if (_live case final lesson?) {
      if (lesson.talk.sessionId == id) return state();
      throw RequestError(
        .sessionLive,
        'session ${lesson.talk.sessionId} is live: stop the current session '
        'first, then ask the follow-up',
      );
    }
    final replay = SessionReplay.of(transcript, warn: all.warn);
    if (replay == null || !replay.conversation.isCardDone) {
      throw bad('its card was not finished in that session; use Repeat');
    }
    if (replay.phone?.isTeaching ?? false) {
      throw bad('the phone still teaches that session; end it there first');
    }
    final card = replay.conversation.cardId;
    final source = _sourceIn(transcript);
    if (!source.cards().any((one) => one.id == card)) {
      throw bad('its card $card is gone from the deck');
    }
    if (isRefused(source, card)) throw _cannotGoOn;
    store.log(id, {'type': 'follow_up_open', 't': clock.time});
    if (!await _resume(transcript, head: _reopened)) throw _cannotGoOn;
    return state();
  });

  /// The learner says whether [card] is done. It pays nothing.
  Future<Json> setCardDone(
    String card, {
    required bool isDone,
    String? subject,
  }) => _queue.run(() async {
    final source = sourceOf(subject);
    final found = source.cards().where((one) => one.id == card).firstOrNull;
    if (found == null) {
      throw RequestError(.unknownCard, 'unknown card ${reprOf(card)}');
    }
    final talk = source.subject == this.source.subject ? _live?.talk : null;
    var session = '';
    if (isDone) {
      final done = source.done();
      refuseLocked(found, done.keys.toSet(), 'mark done', source.waived());
      session = talk?.sessionId ?? done[card] ?? 'manual';
    }
    markByHand(
      source,
      card,
      session,
      isDone: isDone,
      isLocal:
          session.isNotEmpty &&
          localCards(store.transcript(session), warn: all.warn).contains(card),
    );
    if (talk != null && talk.cards.contains(card)) {
      talk.setDone(card, isDone: isDone);
      store.log(talk.sessionId, {
        'type': 'card_done_manual',
        'card': card,
        'done': isDone,
      });
    }
    return state();
  });

  /// Signs which modules are done and which reviews are due.
  void recordModules() => all.state.backfill(clock.time);

  /// All that the page draws.
  Json state() => lessonState(pay, source, _live?.talk, _live?.card);
}
