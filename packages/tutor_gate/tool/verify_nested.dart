/// Both versions of the lock on a real X server that nobody sees.
///
/// Usage: `scripts/verify_nested.sh [WORD]`; with a word, only the cases that
/// have it in their name.
///
/// A widget test cannot say that the lock holds the keyboard and the mouse, or
/// that one that dies gives them back. Each case starts the real program, with
/// a screen, a home folder, system files and a lock queue of its own, so the
/// screen and the list of whoever runs it are never touched.
///
/// Nearly all of a case is a wait for a screen. So they run side by side, and
/// a case waits for nothing that cannot come: not for a lock that has ended,
/// and not for long once a check has failed.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:gatelock_window/nested.dart';

import 'src/gate_run.dart';

/// Longer than a lock needs to take back what it lost.
const _settle = Duration(seconds: 4);

/// How long a check waits, and how long it does after one that failed.
const (Duration, Duration) _patience = (
  Duration(seconds: 40),
  Duration(seconds: 1),
);

/// How many cases run at once.
final int _wide = max(2, min(12, Platform.numberOfProcessors ~/ 2));

class _Case {
  new(this.screen, this.home, this.shots);

  final HiddenScreen screen;
  final LockHome home;
  final Directory shots;
  final List<LockRun> runs = [];

  /// What it says. Cases run side by side, so each says it at its end.
  final List<String> said = [];
  int failed = 0;

  Future<LockRun> start(
    Kind kind, [
    List<String> flags = const [],
    String? display,
  ]) async {
    final run = await home.start(kind, display ?? screen.display, flags);
    runs.add(run);
    return run;
  }

  void check(String what, {required bool isTrue}) {
    said.add('  ${isTrue ? 'ok     ' : 'FAILED '} $what');
    if (!isTrue) failed++;
  }

  /// Whether [isTrue] comes; with [of], it comes only while that lock runs.
  Future<bool> comes(FutureOr<bool> Function() isTrue, {LockRun? of}) async {
    var came = false;
    await becomes(() async {
      // Asked first, so that the last look is after the end of the lock.
      final ended = !(of?.runs ?? true);
      came = await isTrue();
      return came || ended;
    }, limit: failed == 0 ? _patience.$1 : _patience.$2);
    return came;
  }

  Future<void> isLocked(LockRun run, [String when = 'at the start']) async {
    check(
      '$when: it covers the screen',
      isTrue: await comes(screen.isCovered, of: run),
    );
    check(
      '$when: it has the keys and the mouse',
      isTrue: await comes(() => screen.other.isHeld ?? false, of: run),
    );
    check(
      '$when: the consoles are off',
      isTrue: await comes(screen.consolesOff, of: run),
    );
    check('$when: it runs', isTrue: run.runs);
  }

  Future<void> isOpen({bool withConsoles = true}) async {
    check(
      'the keys and the mouse are free',
      isTrue: await comes(() => screen.other.isHeld == false),
    );
    check(
      'the screen is free',
      isTrue: await comes(() async => !await screen.isCovered()),
    );
    if (withConsoles) {
      check(
        'the consoles are back',
        isTrue: await comes(() async => !await screen.consolesOff()),
      );
    }
  }

  Future<void> endsWell(LockRun run, {int code = 0}) async {
    check('the lock ends', isTrue: await run.ends());
    check('its code is $code (${run.code})', isTrue: run.code == code);
    await isOpen();
  }

  /// Keeps a picture, which one colour alone is not: a window covers the
  /// screen before its first frame.
  Future<void> shot(String name) async {
    final file = '${shots.path}/$name.png';
    final spent = Stopwatch()..start();
    final painted = await comes(() async {
      await Process.run('import', [
        '-display', screen.display, '-window', 'root', file, //
      ]);
      final seen = await Process.run('identify', ['-format', '%k', file]);
      return (int.tryParse('${seen.stdout}'.trim()) ?? 0) > 1;
    });
    final after = spent.elapsed.inSeconds;
    check('it paints (after $after s more)', isTrue: painted);
  }
}

typedef _Body = Future<void> Function(_Case at, Kind kind);

const _evening = ['--production', '--evening'];
const _day = ['--production', '--day'];

/// Longer than the lock takes between two looks at the ledger.
const _look = Duration(seconds: 8);

/// The buttons on a monitor of 1152 x 1024.
const (int, int) _open = (540, 548);
const (int, int) _openByDay = (576, 548);
const (int, int) _end = (612, 548);
const (int, int) _stripBack = (1032, 44);
const (int, int) _stripEnd = (1096, 44);

Future<void> _paid(_Case at, Kind kind, List<String> flags) async {
  final run = await at.start(kind, flags);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  at.home.learn(at.home.quota ~/ 2);
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}${flags.last}');
  await at.isLocked(run, 'after a half of it');
  at.home.learn(at.home.quota);
  at.check('it sees the credit', isTrue: await run.ends(_look));
  await at.endsWell(run);
  for (final one in Kind.values) {
    final next = await at.start(one, flags);
    at
      ..check('${one.name} does not lock again', isTrue: await next.ends())
      ..check('its code is 0 (${next.code})', isTrue: next.code == 0);
  }
}

Future<void> _evenings(_Case at, Kind kind) => _paid(at, kind, _evening);

Future<void> _days(_Case at, Kind kind) => _paid(at, kind, _day);

Future<void> _broken(_Case at, Kind kind) async {
  at.home.breakLedger();
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}-broken');
  at.home.learn(1);
  await Future<void>.delayed(_settle);
  await at.isLocked(run, 'when it can be read again');
  at.home.learn(at.home.quota);
  await at.endsWell(run);
}

Future<void> _noScreenByEvening(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening, ':9999');
  at
    ..check('it ends', isTrue: await run.ends(const Duration(seconds: 40)))
    ..check('its code is 3 (${run.code})', isTrue: run.code == 3);
}

/// By day it waits, however long that takes, and locks once there is a screen:
/// that gets a second name, which nobody answers before the link.
Future<void> _noScreenByDay(_Case at, Kind kind) async {
  final number = int.parse(at.screen.display.substring(1));
  final late = Link('/tmp/.X11-unix/X${number + 9000}');
  if (late.existsSync()) late.deleteSync();
  final run = await at.start(kind, _day, ':${number + 9000}');
  try {
    at
      ..check('it waits', isTrue: !await run.ends(const Duration(seconds: 15)))
      ..check('nothing is locked', isTrue: !await at.screen.isCovered());
    late.createSync('/tmp/.X11-unix/X$number');
    await at.isLocked(run, 'with a screen');
  } finally {
    if (late.existsSync()) late.deleteSync();
  }
}

Future<void> _crash(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await run.crash();
  at
    ..check('the lock ends', isTrue: await run.ends())
    ..check('its code says so (${run.code})', isTrue: run.code != 0);
  await at.isOpen(withConsoles: false);
  final next = await at.start(kind.twin, _evening);
  await at.isLocked(next, 'at the next start');
  next.stop();
  await at.endsWell(next);
}

Future<void> _stopped(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  run.stop();
  await at.endsWell(run);
}

Future<void> _busy(_Case at, Kind kind) async {
  at.screen.other.take();
  final run = await at.start(kind, _evening);
  at.check(
    'it covers the screen',
    isTrue: await at.comes(at.screen.isCovered, of: run),
  );
  await Future<void>.delayed(_settle);
  at.screen.other.letGo();
  await at.isLocked(run, 'when the keys are free');
}

Future<void> _ended(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click(_end);
  await at.endsWell(run, code: 10);
}

/// The lock is away, and [done] is what the programs did.
Future<void> _isAway(
  _Case at,
  LockRun run,
  List<String> done, {
  required bool isHeld,
}) async {
  at.check(
    'the programs did $done (${at.home.done})',
    isTrue: await at.comes(() => '${at.home.done}' == '$done', of: run),
  );
  await at.isOpen(withConsoles: !isHeld);
  await Future<void>.delayed(_settle);
  at
    ..check(
      'the consoles are ${isHeld ? 'off' : 'on'}',
      isTrue: await at.screen.consolesOff() == isHeld,
    )
    ..check('it runs', isTrue: run.runs);
}

Future<void> _held(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click(_open);
  await _isAway(at, run, ['hold'], isHeld: true);
  await at.shot('${kind.name}-strip');
  await at.screen.click(_stripBack);
  await at.isLocked(run, 'after the way back');
  at.check(
    'the hold let go (${at.home.done})',
    isTrue: await at.comes(() => at.home.done.contains('let go'), of: run),
  );
  await Future<void>.delayed(_settle);
  await at.screen.click(_open);
  await _isAway(at, run, ['hold', 'let go', 'hold'], isHeld: true);
  at.home.learn(at.home.quota);
  await at.endsWell(run);
  at.check(
    'the hold let go again',
    isTrue: await at.comes(() => at.home.done.length == 4),
  );
}

Future<void> _plain(_Case at, Kind kind) async {
  at.home.dropHold();
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click(_open);
  await _isAway(at, run, ['browser'], isHeld: false);
  await at.screen.click(_stripBack);
  await at.isLocked(run, 'after the way back');
  await Future<void>.delayed(_settle);
  await at.screen.click(_open);
  await _isAway(at, run, ['browser', 'browser'], isHeld: false);
  await at.screen.click(_stripEnd);
  await at.endsWell(run, code: 10);
}

Future<void> _lost(_Case at, Kind kind) async {
  final run = await at.start(kind, _day);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click(_openByDay);
  await _isAway(at, run, ['hold'], isHeld: true);
  at.home.killHold();
  await _isAway(at, run, ['hold', 'i3', 'browser'], isHeld: false);
}

Future<void> _crashWhileHeld(_Case at, Kind kind) async {
  final run = await at.start(kind, _evening);
  await at.isLocked(run);
  await Future<void>.delayed(_settle);
  await at.screen.click(_open);
  await _isAway(at, run, ['hold'], isHeld: true);
  await run.crash();
  at.check(
    'the hold let go (${at.home.done})',
    isTrue: await at.comes(() => at.home.done.contains('let go')),
  );
}

Future<void> _demo(_Case at, Kind kind) async {
  final run = await at.start(kind, const ['--evening']);
  at.check(
    'it covers the screen',
    isTrue: await at.comes(at.screen.isCovered, of: run),
  );
  await Future<void>.delayed(_settle);
  await at.shot('${kind.name}-demo');
  at.check('the consoles stay', isTrue: !await at.screen.consolesOff());
  at.home.learn(at.home.quota);
  await at.endsWell(run);
}

/// Says what broke a case off, apart from its checks.
void warn(String why) => stderr.writeln(why);

const List<(String, _Body, List<Kind>)> _cases = [
  // The longest ones come first, as the whole takes at least as long as they.
  ('held: the tutor is held, and back', _held, [Kind.dart]),
  ('plain: the browser without a hold', _plain, [Kind.dart]),
  ('evening: only the whole quota opens it', _evenings, Kind.values),
  ('day: only the whole quota opens it', _days, Kind.values),
  ('broken: what cannot be read locks', _broken, Kind.values),
  ('lost: a dead hold gives the browser', _lost, [Kind.dart]),
  ('dead: a dead lock ends the hold', _crashWhileHeld, [Kind.dart]),
  ('crash: a dead lock frees all, the next one locks', _crash, Kind.values),
  ('late screen: by day it waits', _noScreenByDay, Kind.values),
  ('no screen: in the evening it ends', _noScreenByEvening, Kind.values),
  ('stopped: a stopped lock frees all', _stopped, Kind.values),
  ('busy: another program has the keys', _busy, Kind.values),
  ('ended: the way out of the evening', _ended, [Kind.dart]),
  ('demo: 1366 x 768', _demo, [Kind.dart]),
];

/// Runs a case, and says how it went. Whether it holds.
Future<bool> _run(String title, _Body body, Kind kind, String built) async {
  final spent = Stopwatch()..start();
  final screen = title.contains(' demo')
      ? await HiddenScreen.start(width: 1366, height: 768)
      : await HiddenScreen.start();
  final shots = Directory('${Directory.systemTemp.path}/tutor_gate_nested')
    ..createSync();
  final at = _Case(screen, LockHome(built), shots);
  try {
    await body(at, kind);
  } on Object catch (error, trace) {
    // The other cases go on.
    warn('$title broke off: $error\n$trace');
    at.check('it goes through', isTrue: false);
  } finally {
    for (final run in at.runs) {
      if (run.runs) run.stop();
      await run.ends();
    }
    await screen.stop();
    at.home.folder.deleteSync(recursive: true);
  }
  stdout.writeln('$title (${spent.elapsed.inSeconds} s)');
  at.said.forEach(stdout.writeln);
  if (at.failed > 0) {
    for (final run in at.runs) {
      run.said.take(40).forEach(stdout.writeln);
    }
  }
  return at.failed == 0;
}

Future<void> main(List<String> args) async {
  final [built, ...words] = args;
  final left = [
    for (final (name, body, kinds) in _cases)
      for (final kind in kinds)
        if (words.every('${kind.name} $name'.contains))
          (title: '${kind.name} $name', body: body, kind: kind),
  ];
  final ran = left.length;
  var bad = 0;
  Future<void> work() async {
    while (left.isNotEmpty) {
      final (:title, :body, :kind) = left.removeAt(0);
      if (!await _run(title, body, kind, built)) bad++;
    }
  }

  await Future.wait([for (var i = 0; i < _wide; i++) work()]);
  stdout.writeln(bad == 0 ? 'all $ran cases hold' : '$bad of $ran cases fail');
  // A word that fits no case is a mistake too.
  exit(bad == 0 && ran > 0 ? 0 : 1);
}
