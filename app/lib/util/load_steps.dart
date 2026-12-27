/// What one wait is made of: its smallest steps, which one runs, how much of
/// it is done and since when (kuhy, 2026-12-24: every loading screen shows the
/// step it is on, how many remain and the time waited).
///
/// A screen makes a [LoadTrack] and does its work inside [LoadTrack.run]. The
/// code below finds it in the Zone ([LoadTrack.current]) and reports each step
/// as it really happens, so no signature in between carries it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tutor/model/request.dart';

/// One step of a wait; [spoken] is what a screen reader says (the screen
/// paints a glyph, `ui/step_bar.dart`).
enum LoadStep {
  /// The app's folder and the lists kept in it.
  store('Opening the saved data'),

  /// This install's id.
  device('Reading the device id'),

  /// Who is signed in.
  login('Looking for the sign-in'),

  /// The id token, refreshed when it is old.
  token('Checking the sign-in'),

  /// The wrapped e2e key's header, from the server.
  keyFetch('Fetching the encryption key'),

  /// The passphrase turned into the key (slow on purpose).
  keyOpen('Opening the encryption key'),

  /// Today's plan as last seen on this device.
  keptPlan("Opening today's saved plan"),

  /// Which account the PC serves.
  meta('Asking what the PC serves'),

  /// claude-phone starts tutor's server (15 minutes the first time).
  phoneStart('Starting the tutor on this phone...'),

  /// The sign-in handed to the phone's server.
  phoneLogin('Handing the sign-in to this phone...'),

  /// Which version of the lists the server has.
  revision('Asking for the newest version'),

  /// The subjects as last seen on this device.
  keptSubjects('Opening the saved subjects'),

  /// The list of subjects.
  subjectList('Downloading the list of subjects'),

  /// Each subject's modules and cards, one at a time.
  subjects('Downloading the subjects'),

  /// One subject's modules and cards.
  subject('Downloading the subject'),

  /// Today's and all-time numbers.
  stats('Downloading the numbers'),

  /// The settings shared by all devices.
  prefs('Downloading the settings'),

  /// Whether a session runs on the PC.
  live('Looking for a running session'),

  /// Changes made offline.
  unsent('Sending the changes made offline'),

  /// Answers and events made on this device.
  logPush('Sending the answers of this device'),

  /// Which devices have answers to read.
  logDevices('Looking for answers of other devices'),

  /// Each device's answers, one at a time.
  logPull('Downloading the answers of other devices'),

  /// Every answer kept on this device.
  logRead('Reading the saved answers'),

  /// The answers turned into what is due and what is learned.
  replay('Working out what is due'),

  /// The new data written to this device.
  save('Saving to this device'),

  /// The sessions as last seen on this device.
  keptSessions('Opening the saved sessions'),

  /// Sessions and marks made offline.
  sessionPush('Sending the session marks made offline'),

  /// The list of sessions.
  sessionList('Downloading the list of sessions'),

  /// Each session's marks, one at a time.
  sessionFlags('Downloading the session marks'),

  /// One session as last seen on this device.
  keptSession('Opening the saved session'),

  /// One session's turns.
  session('Downloading the session'),

  /// The first tutor turn is still being written.
  prepare('The tutor is preparing this card...'),

  /// A request sealed and on its way to the server.
  send('Sending the request'),

  /// The request is on the server; the PC has not taken it yet.
  queue('Sent; waiting for the PC...'),

  /// The PC took the request.
  claim('The PC picked it up...'),

  /// The model writes.
  think('Tutor is thinking...'),

  /// The tutor looks something up while it thinks.
  research('Researching...'),

  /// The PC looks for pictures.
  images('Finding pictures...'),

  /// The PC checks the pictures it found.
  checkImages('Checking the pictures...'),

  /// The answer is on its way back.
  publish('Publishing the reply...'),

  /// Pictures the user attached, one at a time.
  upload('Uploading the pictures'),

  /// The phone's Anki app comes up.
  ankiOpen('Syncing AnkiDroid...'),

  /// The focus project as last seen on this device.
  keptFocus('Opening the saved project'),

  /// Anki's reviews become the tutor's.
  ankiCount('Counting the Anki reviews');

  new(this.spoken);

  /// The step as a sentence, spoken only.
  final String spoken;
}

/// One wait: its steps in order, the one that runs and the time so far.
class LoadTrack extends ChangeNotifier {
  /// Creates the wait of [steps]. [parent] follows along: a request sent
  /// inside a bigger wait moves that one's bar too. [since] = when the wait
  /// began if not now, [before] = how many steps of it were over by then;
  /// [clock] is the wall clock (tests).
  new(
    List<LoadStep> steps, {
    this.parent,
    this.before = 0,
    DateTime? since,
    DateTime Function()? clock,
  }) : _steps = [...steps],
       _clock = clock ?? DateTime.now {
    _since = since ?? _clock();
  }

  /// The wait this one is a part of.
  final LoadTrack? parent;

  /// How many steps were over before the first of [steps]: they count and
  /// show as done.
  final int before;

  final List<LoadStep> _steps;
  final DateTime Function() _clock;
  late final DateTime _since;
  int _at = 0;
  int _part = 0;
  int _of = 0;
  bool _done = false;
  bool _told = false;

  static const _key = #tutorLoadTrack;

  /// The wait the running code belongs to; null outside one and once it is
  /// over (work that goes on in the background reports to nobody).
  static LoadTrack? get current {
    final track = Zone.current[_key] as LoadTrack?;
    return track == null || track._done ? null : track;
  }

  /// The steps, in the order they run.
  List<LoadStep> get steps => List.unmodifiable(_steps);

  /// The step that runs; null = a wait without steps.
  LoadStep? get step => _steps.isEmpty ? null : _steps[_at];

  /// The running step's number, from 1.
  int get number => _steps.isEmpty ? 0 : before + _at + 1;

  /// How many steps there are.
  int get total => _steps.isEmpty ? 0 : before + _steps.length;

  /// How many steps come after the running one.
  int get remaining => total - number;

  /// How many of the running step's parts are done, of [of].
  int get part => _part;

  /// How many parts the running step has; 0 = it has none to count.
  int get of => _of;

  /// Whether the wait is over.
  bool get isDone => _done;

  /// The time waited so far.
  Duration get elapsed {
    final d = _clock().difference(_since);
    return d.isNegative ? Duration.zero : d;
  }

  /// How full segment [index] of the bar is, 0 to 1.
  double fill(int index) {
    final running = before + _at;
    if (_done || index < running) return 1;
    if (index > running || _of == 0) return 0;
    return _part / _of;
  }

  /// Runs [work] with this as [current].
  T run<T>(T Function() work) => runZoned(work, zoneValues: {_key: this});

  /// Runs [work] so that nothing in it counts for the wait around it.
  static T aside<T>(T Function() work) =>
      runZoned(work, zoneValues: {_key: null});

  /// Runs [work] as this wait; it is over when the work is.
  Future<T> follow<T>(Future<T> Function() work) async {
    try {
      return await run(work);
    } finally {
      done();
    }
  }

  /// [step] runs now, [part] of its [of] parts done. A step that is not
  /// planned, or already behind (a second try), changes nothing: a bar never
  /// goes back.
  void at(LoadStep step, {int part = 0, int of = 0}) {
    parent?.at(step, part: part, of: of);
    if (_done) return;
    final index = _steps.indexOf(step);
    if (index < _at) return;
    if (index == _at && part == _part && of == _of) return;
    _at = index;
    _of = of < 0 ? 0 : of;
    _part = part.clamp(0, _of);
    _changed();
  }

  /// [steps] turned out to be needed too: they run after the current one.
  /// The ones already planned stay where they are.
  void also(List<LoadStep> steps) {
    parent?.also(steps);
    if (_done) return;
    final missing = [
      for (final s in steps)
        if (!_steps.contains(s)) s,
    ];
    if (missing.isEmpty) return;
    _steps.insertAll(_steps.isEmpty ? 0 : _at + 1, missing);
    _changed();
  }

  /// [step] runs now, planned or not: an unplanned one joins the list first.
  void reach(LoadStep step) {
    also([step]);
    at(step);
  }

  /// [step] is over: if it was the running one, the next one runs.
  void passed(LoadStep step) {
    parent?.passed(step);
    if (_done || this.step != step || remaining == 0) return;
    at(_steps[_at + 1]);
  }

  /// The wait is over; what still runs inside it no longer counts.
  void done() {
    if (_done) return;
    _done = true;
    _changed();
  }

  // Told in a microtask: a step may begin inside a build, where a listener
  // must not mark itself dirty.
  void _changed() {
    if (_told) return;
    _told = true;
    scheduleMicrotask(() {
      _told = false;
      notifyListeners();
    });
  }
}

/// A piece of work together with the wait it is ([track]), for a screen that
/// loads once and builds from [future].
class Load<T> {
  /// Starts [work] as a wait of [steps].
  new(List<LoadStep> steps, Future<T> Function() work)
    : track = LoadTrack(steps) {
    future = track.follow(work);
  }

  /// How far it is.
  final LoadTrack track;

  /// Its result.
  late final Future<T> future;
}

/// The steps of the waits this app knows, in the order they run. The `at`
/// calls that report them sit in the code that does the work.
abstract final class Steps {
  /// The app's start up to the first screen.
  static const List<LoadStep> gate = [
    LoadStep.store,
    LoadStep.device,
    LoadStep.login,
  ];

  /// The key gate.
  static const List<LoadStep> key = [
    LoadStep.token,
    LoadStep.keyFetch,
    LoadStep.keyOpen,
  ];

  /// A request the PC answers. When the PC says it does more (it looks for
  /// pictures), that step joins the list ([LoadTrack.reach]).
  static const List<LoadStep> request = [
    LoadStep.send,
    LoadStep.queue,
    LoadStep.claim,
    LoadStep.publish,
  ];

  /// A request the tutor itself answers: it always thinks.
  static const List<LoadStep> tutorRequest = [
    LoadStep.send,
    LoadStep.queue,
    LoadStep.claim,
    LoadStep.think,
    LoadStep.publish,
  ];

  static const Set<RequestKind> _tutorKinds = {
    RequestKind.sessionStart,
    RequestKind.sessionResume,
    RequestKind.message,
    RequestKind.next,
    RequestKind.followUpOpen,
  };

  /// The steps of a request of [kind].
  static List<LoadStep> of(RequestKind kind) =>
      _tutorKinds.contains(kind) ? tutorRequest : request;

  /// The step a worker's [phase] is; null = a phase this build does not know.
  static LoadStep? ofPhase(Phase phase) => switch (phase) {
    Phase.claimed => LoadStep.claim,
    Phase.thinking => LoadStep.think,
    Phase.images => LoadStep.images,
    Phase.checkingImages => LoadStep.checkImages,
    Phase.publishing => LoadStep.publish,
    Phase.unknown => null,
  };

  /// What Home shows.
  static const List<LoadStep> home = [
    LoadStep.meta,
    LoadStep.revision,
    LoadStep.keptSubjects,
    LoadStep.subjectList,
    LoadStep.subjects,
    LoadStep.stats,
    LoadStep.prefs,
    LoadStep.live,
    LoadStep.unsent,
    LoadStep.logPush,
    LoadStep.logDevices,
    LoadStep.logPull,
    LoadStep.logRead,
    LoadStep.replay,
  ];

  /// The start screen's look for today's plan.
  static const List<LoadStep> plan = [LoadStep.keptPlan, ...request];

  /// The start screen: today's plan, else Home.
  static const List<LoadStep> start = [...plan, ...home];

  /// The app's first wait: from its first frame to the first screen.
  static const List<LoadStep> first = [...gate, ...key, ...start];

  /// One subject's plan.
  static const List<LoadStep> subject = [
    LoadStep.token,
    LoadStep.subject,
    LoadStep.keptSubjects,
    LoadStep.save,
  ];

  /// The numbers alone.
  static const List<LoadStep> stats = [
    LoadStep.token,
    LoadStep.stats,
    LoadStep.save,
  ];

  /// The numbers with the subjects' names.
  static const List<LoadStep> progress = [...stats, LoadStep.keptSubjects];

  /// The Anki sync: AnkiDroid is told, then its credit is waited for.
  static const List<LoadStep> anki = [LoadStep.ankiOpen, LoadStep.ankiCount];

  /// The pictures of an answer, then the request that names them.
  static const List<LoadStep> evidence = [LoadStep.upload, ...request];

  /// The focus screen: the kept status, the time counted offline, the PC's.
  static const List<LoadStep> focus = [
    LoadStep.keptFocus,
    LoadStep.unsent,
    ...request,
  ];

  /// The charts, worked out on this device.
  static const List<LoadStep> charts = [
    LoadStep.keptSubjects,
    LoadStep.logRead,
    LoadStep.replay,
  ];

  /// One module's cards, with the newest answers of every device.
  static const List<LoadStep> module = [
    LoadStep.logDevices,
    LoadStep.logPull,
    ...charts,
  ];

  /// The list of sessions.
  static const List<LoadStep> sessions = [
    LoadStep.keptSessions,
    LoadStep.sessionPush,
    LoadStep.token,
    LoadStep.sessionList,
    LoadStep.sessionFlags,
    LoadStep.save,
  ];

  /// The live session: the kept one, what runs now, its turns.
  static const List<LoadStep> liveSession = [
    LoadStep.keptSession,
    LoadStep.live,
    ...followed,
  ];

  /// The turns of a session whose id is known.
  static const List<LoadStep> followed = [LoadStep.session, LoadStep.prepare];

  /// One session's transcript.
  static const List<LoadStep> transcript = [
    LoadStep.keptSession,
    LoadStep.token,
    LoadStep.session,
    LoadStep.save,
    LoadStep.sessionPush,
    LoadStep.sessionList,
    LoadStep.sessionFlags,
  ];
}
