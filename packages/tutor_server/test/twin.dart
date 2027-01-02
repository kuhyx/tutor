/// Runs the Python twin for a test: one JSON job in, its answer out.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/store.dart';

/// The Python of `uv`, as the server needs packages that the system lacks.
final String _python =
    Platform.environment['TUTOR_PYTHON'] ??
    '${Platform.environment['HOME']}/src/tutor/.venv/bin/python';

/// Where all Pythons share what they compiled: to compile the tutor is a
/// quarter of their start, and its folder stays clean.
final _bytecode = Directory('${Directory.systemTemp.path}/tutor_twin_bytecode');

/// A Python that says nothing for so long hangs, and is stopped. Less than the
/// 30 s that a test has, so that the failure names the script.
const _patience = Duration(seconds: 25);

/// So many checks of one test file run [beside] it at most.
const _width = 4;
final _running = <Future<void>>{};

/// Runs [check] beside the rest of the test, which passes only if it does.
///
/// For a round that waits for Python: the next one need not wait too. What
/// [check] reads must not change after this call. Waits while [_width] run.
Future<void> beside(Future<void> Function() check) async {
  while (_running.length >= _width) {
    await Future.any(_running);
  }
  final done = check()..ignore(); // The tear-down reports how it ended.
  late final Future<void> settled;
  settled = done
      .then((_) {}, onError: (Object error) => printOnFailure('$error'))
      .whenComplete(() => _running.remove(settled));
  _running.add(settled);
  addTearDown(() => done);
}

/// What `test/[script]` prints for [job].
///
/// It gets a home of its own: what a test makes up must never reach the caches
/// and the data of the user.
Future<Object?> askPython(String script, Object? job) async =>
    await (await startPython(script, job)).answer;

/// As [askPython], but ends once Python has the job, so that a long one runs
/// beside the Dart side.
///
/// It reads and writes files: a pipe is full after 64 KB, and Python would then
/// wait for as long as the Dart side is at work.
Future<({Future<Object?> answer})> startPython(
  String script,
  Object? job,
) async {
  final (:folder, :ended) = await _run({
    'script': 'test/$script',
  }, jsonEncode(job));
  return (answer: _answerOf(ended, script, folder));
}

Future<({Directory folder, Future<int> ended})> _run(
  Json what,
  String input,
) async {
  final folder = Directory.systemTemp.createTempSync('tutor_twin');
  addTearDown(() => folder.deleteSync(recursive: true));
  final home = Directory('${folder.path}/home')..createSync();
  File('${folder.path}/job').writeAsStringSync(input);
  final nest = await (_nest ??= _Nest.open());
  final ended = nest.run({
    ...what,
    'folder': folder.path,
    'home': home.path,
    'patience': _patience.inSeconds,
  });
  return (folder: folder, ended: ended);
}

/// As `Process.start` for a program that reads nothing, but not as a fork of
/// this process.
///
/// All tests of a suite share one process. After a fork each page that any of
/// them writes to must be copied, so that each start holds up every test.
Future<Process> launch(
  String program,
  List<String> words, {
  Map<String, String> environment = const {},
}) async {
  final (:folder, :ended) = await _run({
    'words': [program, ...words],
    'env': environment,
  }, '');
  return _Launched(ended, folder);
}

class _Launched implements Process {
  new(this.exitCode, this._folder);

  @override
  final Future<int> exitCode;

  final Directory _folder;

  Stream<List<int>> _said(String name) async* {
    await exitCode;
    yield File('${_folder.path}/$name').readAsBytesSync();
  }

  @override
  late final Stream<List<int>> stdout = _said('out');

  @override
  late final Stream<List<int>> stderr = _said('err');

  @override
  late final IOSink stdin = IOSink(StreamController()..stream.drain<void>());

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

Future<Object?> _answerOf(
  Future<int> ended,
  String script,
  Directory folder,
) async {
  final code = await ended;
  final said = File('${folder.path}/err').readAsStringSync();
  final hung = code == -ProcessSignal.sigalrm.signalNumber;
  expect(code, 0, reason: hung ? '$script hung for $_patience: $said' : said);
  return jsonDecode(File('${folder.path}/out').readAsStringSync());
}

/// The one of the test that runs.
Future<_Nest>? _nest;

/// A Python with `twin_nest.py`, which has the slow imports behind it and forks
/// for each script.
class _Nest {
  new _(this._run) {
    _run.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
      line,
    ) {
      final [id as int, code as int] = jsonDecode(line) as List<Object?>;
      _waiting.remove(id)!.complete(code);
    });
  }

  final Process _run;
  final _waiting = <int, Completer<int>>{};
  var _count = 0;

  /// Until the test ends.
  static Future<_Nest> open() async {
    final home = Directory.systemTemp.createTempSync('tutor_nest');
    addTearDown(() => home.deleteSync(recursive: true));
    final run = await Process.start(
      _python,
      ['test/twin_nest.py'],
      environment: {
        'PYTHONPATH': '../..',
        'PYTHONPYCACHEPREFIX': _bytecode.path,
        'HOME': home.path,
      },
    );
    final nest = _Nest._(run);
    final said = run.stderr.transform(utf8.decoder).join();
    addTearDown(() async {
      _nest = null;
      // What runs beside the test is awaited only after this tear-down.
      await Future.wait([for (final one in nest._waiting.values) one.future])
          .timeout(_patience);
      await run.stdin.close();
      await nest._end;
    });
    nest._end = run.exitCode.then((code) async {
      final why = StateError('twin_nest.py ended with $code: ${await said}');
      for (final one in nest._waiting.values) {
        one.completeError(why);
      }
      expect(code, 0, reason: '$why');
    })..ignore(); // The tear-down reports it.
    return nest;
  }

  late final Future<void> _end;

  /// How the script of [job] ends.
  Future<int> run(Json job) {
    final id = _count++;
    _run.stdin.writeln(jsonEncode({...job, 'id': id}));
    return (_waiting[id] = Completer<int>()).future;
  }
}

/// Copies the folder [from] to [to], and answers [to]; no fork as for a `cp`.
Directory copyFolder(Directory from, String to) {
  final copy = Directory(to)..createSync(recursive: true);
  for (final one in from.listSync(followLinks: false)) {
    final there = '$to/${one.uri.pathSegments.lastWhere((p) => p.isNotEmpty)}';
    switch (one) {
      case final Directory folder:
        copyFolder(folder, there);
      case final File file:
        file.copySync(there);
      case final Link link:
        Link(there).createSync(link.targetSync());
    }
  }
  return copy;
}
