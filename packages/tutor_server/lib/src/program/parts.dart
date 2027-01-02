/// All parts of the tutor on this PC, each made once when it is first used.
///
/// The server and the commands take what they need from here, so a command
/// that only reads a file starts nothing.
library;

import 'dart:io';

import 'package:focus_project/focus_project.dart' show FocusProjects;
import 'package:sql_drills/sql_drills.dart' show SqlDrills;
import 'package:tutor_server/src/anki/anki_pay.dart';
import 'package:tutor_server/src/anki/collection.dart';
import 'package:tutor_server/src/app_change.dart';
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/card_maker.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/diagram.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/guard_route.dart';
import 'package:tutor_server/src/images.dart';
import 'package:tutor_server/src/lean_check.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/lessons.dart';
import 'package:tutor_server/src/live_lesson.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/media.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/signed_doc.dart';
import 'package:tutor_server/src/signed_state.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/sql/drill_desk.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/unit_credit.dart';
import 'package:tutor_server/src/unit_problems.dart';
import 'package:tutor_server/src/wiki.dart';

/// The seconds of the clock of this PC.
double secondsNow() => DateTime.now().microsecondsSinceEpoch / 1e6;

/// The parts.
class TutorParts {
  /// As [environment] says where things are. [repo] has the first deck, the
  /// scripts and the page; [warn] gets what goes to the log. Only if it
  /// [isSimulated] may a reply move the clock ahead.
  new({
    required this.environment,
    required this.repo,
    required this.warn,
    this.isSimulated = false,
  });

  /// The environment of this process.
  final Map<String, String> environment;

  /// The release that runs.
  final Directory repo;

  /// Gets what goes to the log.
  final void Function(String) warn;

  /// The log of the relay. What is only good to know is left out.
  void log(String level, String line) {
    if (level != 'INFO') warn('$level: $line');
  }

  /// What kuhy types to run the tutor; the tasks for him name it.
  String get command => '~/.local/lib/tutor-live/current/server/bin/tutor';

  /// Whether a reply may move the clock ahead.
  final bool isSimulated;

  /// The home folder of the user.
  late final home = Directory(environment['HOME']!);

  /// Where the ledger and the key are.
  late final paths = LedgerPaths.ofUser(environment);

  /// The data of the tutor.
  Directory get data => paths.folder;

  /// The clock of the lessons.
  late final clock = LessonClock(secondsNow);

  /// The transcripts.
  late final store = Store(data);

  /// The ledger.
  late final CreditLedger ledger = CreditLedger(paths, warn: warn);

  /// The projects for which he has to show work.
  late final projects = FocusProjects(log: warn);

  /// Pays what he learned.
  late final credit = UnitCredit(ledger);

  /// When Claude was away.
  late final outageLog = OutageLog(data, warn: warn);

  /// The same, and what finds it out.
  late final outages = Outages(outageLog, now: secondsNow, warn: warn);

  /// What all calls of a model share.
  late final host = ModelHost(
    faults: ModelFaults.of(environment, warn: warn),
    outages: outages,
    warn: warn,
  );

  /// How Claude is started.
  late final setup = ClaudeSetup(
    environment: environment,
    sandbox: '${repo.path}/scripts/tutor_model_sandbox.sh',
    warn: warn,
  );

  /// The model of this PC.
  late final local = LocalModel(environment: environment, warn: warn);

  /// The single questions to a model.
  late final calls = ModelCalls(setup: setup, host: host, local: local);

  /// All subjects.
  late final all = Curriculum(
    state: LearnedState(data, keyFile: paths.keyFile, warn: warn),
    clock: () => clock.ms,
    models: CurriculumModels.of(calls),
    wiki: Wiki.ofUser(Sources.ofUser(warn: warn)),
    phase: TheoryPhase.ofUser(
      keyFile: paths.keyFile,
      warn: warn,
      environment: environment,
    ),
  );

  /// Checks the proofs of the cards.
  late final lean = LeanCheck.ofUser(warn: warn, environment: environment);

  /// The documents that only this PC signs.
  late final docs = SignedDocs(keyFile: paths.keyFile, warn: warn);

  /// What he did on a problem before.
  late final rework = ReworkHistory.ofUser(
    data,
    warn: warn,
    environment: environment,
  );

  /// The files of the post-mortems.
  late final postmortems = PostmortemFiles(
    root: Directory('${data.path}/postmortems'),
    guard: rework.guard,
  );

  /// What the post-mortems found for later units.
  late final lessons = Lessons(postmortems.root, docs);

  /// Changes cards.
  late final editor = CardEditor(all);

  /// Writes the cards of a module.
  late final maker = CardMaker(
    all: all,
    lean: lean,
    lessons: lessons,
    problems: UnitProblems.here(environment, warn: warn),
  );

  /// The drawings.
  late final diagrams = Diagrams.ofUser(environment);

  /// The photos.
  late final images = Images(
    Directory(switch (environment['TUTOR_IMAGE_CACHE']) {
      final String said when said.isNotEmpty => said,
      _ => '${home.path}/.cache/tutor/images',
    }),
  );

  /// The lessons; [openSession] starts the model of one.
  Engine engineWith(OpenSession openSession) => Engine(
    store,
    all,
    repo,
    clock: clock,
    credit: credit,
    media: Media(images: images, diagrams: diagrams, warn: warn),
    apps: AppChanges(data, board: boardFolder(environment), warn: warn),
    rework: rework,
    openSession: openSession,
    isSimulated: isSimulated,
  );

  /// Asks the lock for LeetCode.
  late final guard = GuardRoute.ofUser(warn: warn, environment: environment);

  /// The drills in SQL.
  late final desk = DrillDesk(SqlDrills(environment: environment));

  /// The coach of the lock for LeetCode.
  late final coachProgram = CoachProgram(home, warn: warn);

  /// The same with the toolbox of the user.
  late final coach = Coach(coachProgram, File('${data.path}/lc_toolbox.json'));

  /// Pays the reviews in Anki while Claude is away.
  late final anki = AnkiPay(
    AnkiCollection.ofUser(environment, warn: warn),
    outages: outageLog,
    credit: credit,
  );

  /// What he wrote about cards and lessons.
  late final reports = FeedbackLog(data, now: DateTime.now);

  /// The rows for the locks of the other PC.
  late final signed = SignedState(paths, warn: warn);

  /// Ends the programs that were started here.
  Future<void> close() async => await lean.repl.stop();
}

/// The release that [program] is a part of: the nearest folder above it, or
/// above the current one, that has the first deck.
Directory releaseOf(String program) {
  for (final start in [File(program).parent, Directory.current]) {
    for (var at = start.absolute; at.path != at.parent.path; at = at.parent) {
      if (File('${at.path}/scripts/tutor_model_sandbox.sh').existsSync()) {
        return at;
      }
    }
  }
  throw StateError('no release of the tutor above $program');
}
