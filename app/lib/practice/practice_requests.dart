/// A module's practice task: `practice_open` / `practice_turn` /
/// `practice_run` bodies and results (tutor/relay/practice.py;
/// DOCS-contract-practice.md).
library;

import 'package:tutor/model/json.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/sql/lesson_models.dart';

/// The three kinds of practice task.
enum PracticeKind {
  /// A concrete situation: what would kuhy do, and why.
  scenario('scenario'),

  /// The same, on one of kuhy's own repos.
  ownCode('own_code'),

  /// A runnable Python experiment.
  lab('lab');

  new(this.wire);

  /// Name on the wire.
  final String wire;

  /// Parses a wire name.
  static PracticeKind parse(String s) => byWire(values, s, (k) => k.wire);
}

/// What the task asks: title, brief, what a pass needs, a lab's starter.
typedef PracticeTask = ({
  String title,
  String briefMd,
  List<String> criteria,
  String starter,
});

/// One run of a lab's code in the sandbox.
typedef PracticeRun = ({
  bool ok,
  int returncode,
  bool timedOut,
  int ms,
  String stdout,
  String stderr,
});

/// One of kuhy's repos: its name and newest commit day.
typedef PracticeRepo = ({String name, String last});

/// An opened (or resumed) task.
typedef PracticeState = ({
  String practiceId,
  String moduleTitle,
  PracticeKind kind,
  String? repo,
  bool passed,
  PracticeTask task,
  List<Bubble> thread,
  String code,
  PracticeRun? lastRun,
  List<String> files,
  int passedCount,
});

/// A `practice_open` result: a task, or the repos to pick one from, or the
/// writer's reason the kind does not fit the module.
typedef PracticeOpened = ({
  PracticeState? state,
  List<PracticeRepo> repos,
  String? unfit,
});

/// One judged turn.
typedef PracticeTurn = ({
  String replyMd,
  String verdict,
  bool passed,
  int passedCount,
});

/// `practice_open` on [module] of [subject]; [repo] for an own-code task,
/// [fresh] writes a new task even when one is open.
RequestBody practiceOpen(
  String subject,
  String module,
  PracticeKind kind, {
  String? repo,
  bool fresh = false,
}) => RequestBody.raw(RequestKind.practiceOpen, {
  'subject': subject,
  'module': module,
  'kind': kind.wire,
  'repo': ?repo,
  if (fresh) 'new': true,
});

final _sha = RegExp(r'^[0-9a-f]{7,40}$');

/// `practice_turn`: kuhy's answer; [attach] (a tracked path or a commit
/// sha) of [repo] goes with it.
RequestBody practiceTurn(
  String practiceId,
  String text, {
  String? repo,
  String? attach,
}) => RequestBody.raw(RequestKind.practiceTurn, {
  'practice_id': practiceId,
  'text': text,
  if (repo != null && attach != null)
    'attach': {'repo': repo, _sha.hasMatch(attach) ? 'commit' : 'path': attach},
});

/// `practice_run`: a lab's [code].
RequestBody practiceRun(String practiceId, String code) => RequestBody.raw(
  RequestKind.practiceRun,
  {'practice_id': practiceId, 'code': code},
);

PracticeTask _task(Json j) => (
  title: str(j, 'title'),
  briefMd: str(j, 'brief_md'),
  criteria: strings(j, 'criteria'),
  starter: strOr(j, 'starter') ?? '',
);

/// Parses a `practice_run` result (also an open's `last_run`).
PracticeRun parsePracticeRun(Json j) => (
  ok: flag(j, 'ok'),
  returncode: integer(j, 'returncode'),
  timedOut: flag(j, 'timed_out'),
  ms: integer(j, 'ms'),
  stdout: strOr(j, 'stdout') ?? '',
  stderr: strOr(j, 'stderr') ?? '',
);

PracticeRepo _repo(Object? v) {
  final j = asJson(v, 'repo');
  return (name: str(j, 'name'), last: strOr(j, 'last') ?? '');
}

/// Parses a `practice_open` result.
PracticeOpened parsePracticeOpened(Json j) {
  final repos = listOf(j, 'repos', _repo);
  if (j['practice_id'] == null) {
    final unfit = strOr(j, 'unfit');
    if (unfit == null && !flag(j, 'needs_repo')) {
      throw const FormatException('practice_open: no task');
    }
    return (state: null, repos: repos, unfit: unfit);
  }
  final run = objOr(j, 'last_run');
  final state = (
    practiceId: str(j, 'practice_id'),
    moduleTitle: strOr(j, 'module_title') ?? str(j, 'module'),
    kind: PracticeKind.parse(str(j, 'kind')),
    repo: strOr(j, 'repo'),
    passed: str(j, 'status') == 'passed',
    task: _task(asJson(j['task'], 'task')),
    thread: listOf(j, 'thread', parseBubble),
    code: strOr(j, 'code') ?? '',
    lastRun: run == null ? null : parsePracticeRun(run),
    files: strings(j, 'files'),
    passedCount: intOr(j, 'passed') ?? 0,
  );
  return (state: state, repos: repos, unfit: null);
}

/// Parses a `practice_turn` result.
PracticeTurn parsePracticeTurn(Json j) => (
  replyMd: strOr(j, 'reply_md') ?? '',
  verdict: strOr(j, 'verdict') ?? 'none',
  passed: str(j, 'status') == 'passed',
  passedCount: intOr(j, 'passed') ?? 0,
);
