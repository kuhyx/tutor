/// The relay of this PC: the worker, its handlers and its jobs, made of the
/// [TutorParts].
library;

import 'dart:io';

import 'package:tutor_server/src/anki/anki_watch.dart';
import 'package:tutor_server/src/build_requests.dart';
import 'package:tutor_server/src/card_paths.dart';
import 'package:tutor_server/src/coach/solution_run.dart';
import 'package:tutor_server/src/drill.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/flag_fix.dart';
import 'package:tutor_server/src/leetcode_bar.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_retry.dart';
import 'package:tutor_server/src/practice/repos.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/program/postmortems.dart';
import 'package:tutor_server/src/read_mode.dart';
import 'package:tutor_server/src/relay/build_queue.dart';
import 'package:tutor_server/src/relay/card_work.dart';
import 'package:tutor_server/src/relay/chat_handlers.dart';
import 'package:tutor_server/src/relay/coach_cards_handler.dart';
import 'package:tutor_server/src/relay/coach_handlers.dart';
import 'package:tutor_server/src/relay/coach_turn_handler.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/curriculum_sync.dart';
import 'package:tutor_server/src/relay/done_map.dart';
import 'package:tutor_server/src/relay/feedback_drain.dart';
import 'package:tutor_server/src/relay/focus_handlers.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/local_page.dart';
import 'package:tutor_server/src/relay/mock_handler.dart';
import 'package:tutor_server/src/relay/model_gate.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/relay/phone_intake.dart';
import 'package:tutor_server/src/relay/phone_report.dart';
import 'package:tutor_server/src/relay/picture_urls.dart';
import 'package:tutor_server/src/relay/plan_handlers.dart';
import 'package:tutor_server/src/relay/practice_handlers.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/rework_handlers.dart';
import 'package:tutor_server/src/relay/sql_coach_handlers.dart';
import 'package:tutor_server/src/relay/sql_handlers.dart';
import 'package:tutor_server/src/relay/sql_lesson_handler.dart';
import 'package:tutor_server/src/relay/worker.dart';

/// Runs the relay beside the page of this PC.
class RelayHost {
  /// Serves [engine] of [parts] over [tree], as the worker [name]. [serving]
  /// is the one that the sessions of the engine tell what they do.
  new(
    this.parts,
    this.engine,
    this.tree, {
    required this.serving,
    required this.name,
  });

  /// What is on this PC.
  final TutorParts parts;

  /// The lessons.
  final Engine engine;

  /// The database, with its copy.
  final LocalFirst tree;

  /// Has the request that is served.
  final Serving serving;

  /// The id of this worker.
  final String name;

  /// What all parts of the relay share.
  late final RelayParts relay = RelayParts(
    tree: tree,
    engine: engine,
    publisher: Publisher(
      tree,
      engine,
      _done,
      bar: LeetcodeBar(parts.all, parts.credit, parts.guard),
      pictureUrl: PictureUrls.ofUser(
        warn: parts.warn,
        environment: parts.environment,
      ).of,
      diagrams: parts.diagrams.folder,
    ),
    done: _done,
    serving: serving,
    worker: name,
    now: secondsNow,
    log: parts.log,
  );

  late final _done = DoneMap(
    File('${parts.data.path}/requests_done.jsonl'),
    secondsNow(),
    log: parts.log,
  );
  final _building = OneByOne();
  late final _retry = OutageRetry(parts.all, parts.outageLog);
  late final _queue = BuildQueue(
    building: _building,
    make: (unit) async {
      final (subject, module) = unit;
      await (module.isEmpty
          ? _retry.redraft(subject)
          : parts.maker.generate(subject, module));
    },
    isHidden: (subject) => parts.all.archived().contains(subject),
    log: parts.log,
  );
  late final _curriculum = CurriculumSync(
    relay,
    credit: parts.credit,
    queue: _queue,
    retry: _retry,
  );
  late final _phones = PhoneIntake(relay, parts.reports);
  late final _phoneReport = PhoneReport(relay, parts.projects);
  late final _server = RequestServer(
    relay,
    handlers: handlers,
    sync: _curriculum.sync,
    building: _building,
    poke: _phoneReport.poke,
    beforeResume: _phones.beforeResume,
  );
  late final CardWork _cards = CardWork(
    relay,
    _server,
    paths: CardPaths(parts.all.subjects, parts.all.models.draft),
    outages: parts.outageLog,
    fix: FlagFixer(parts.editor, parts.lean, wait: () => _cards.wait()).fix,
    sync: _curriculum.sync,
  );
  late final _anki = AnkiWatch(
    parts.anki.collection,
    () => parts.anki.payQuietly(secondsNow()),
  );

  /// Serves the requests and does the work in the background.
  late final worker = RelayWorker(
    relay,
    server: _server,
    curriculum: _curriculum,
    unlockTree: () => unlock(
      tree,
      relayPassphrase(parts.log, environment: parts.environment),
    ),
    takePhone: _phones.sync,
    jobs: [
      (
        name: 'the reports of the phone',
        every: const Duration(minutes: 1),
        isLater: false,
        run: FeedbackDrain(relay, parts.reports).run,
      ),
      _phoneReport.job,
      ..._cards.jobs(parts.environment),
      ...PostmortemParts(parts).watch.jobs(
        parts.environment,
        isBusy: () => _cards.isBusy,
        sync: _curriculum.sync,
      ),
    ],
  );

  /// The fast way for the page on this PC.
  late final page = LocalPage(
    relay,
    tree,
    inbox: worker.inbox,
    server: _server,
    beat: worker.beat,
  );

  /// The handler of each kind of request.
  late final Map<String, RequestHandler> handlers = {
    for (final MapEntry(key: kind, value: work) in buildRequestsOf(
      parts.all,
    ).entries)
      kind: (context) => work(context.body),
    ...chatHandlers(
      ModelGate(parts.outages, parts.local, parts.setup),
      drill: Drill(engine.store, engine.all, engine.repo, parts.credit),
      read: ReadMode(engine.store, engine.all, parts.credit),
      anki: parts.anki,
    ),
    ...planHandlers,
    ...reworkHandlers,
    ...FocusHandlers(parts.projects).byKind,
    ...PracticeHandlers(Repos.ofUser(parts.data, log: parts.log)).byKind,
    ...SqlHandlers(parts.desk, parts.projects).byKind,
    ...SqlCoachHandlers(parts.desk).byKind,
    ...SqlLessonHandler(parts.desk, parts.projects).byKind,
    ...CoachHandlers(
      parts.coach,
      parts.projects,
      SolutionRun(parts.desk, warn: parts.warn),
    ).byKind,
    ...CoachTurnHandler(parts.coach, parts.projects).byKind,
    ...CoachCardsHandler(parts.coach, parts.projects).byKind,
    ...MockHandler(parts.desk, parts.projects).byKind,
  };

  /// Begins; what needs the database waits for it in the background.
  void start() {
    worker.start();
    _anki.start();
  }

  /// Lets the request that runs end, and leaves.
  Future<void> stop() async {
    await worker.stop();
    await _anki.stop();
  }
}
