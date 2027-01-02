/// A Lean that stays open, so that Mathlib is loaded once (some 4 GB) and the
/// check of a card then takes milliseconds.
///
/// It takes one card at a time. It ends after ten minutes without a check, and
/// after 400 checks, as it keeps what each one defined.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// Lean ended, or said something that is not its JSON.
class LeanCrash implements Exception {
  /// As [message] says.
  const new(this.message);

  /// What happened.
  final String message;

  @override
  String toString() => message;
}

class _Process {
  new(this._process) {
    final part = <String>[];
    _process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (pythonStrip(line).isNotEmpty) {
              part.add(line);
            } else if (part.isNotEmpty) {
              _answers.add(part.join('\n'));
              part.clear();
            }
          },
          onDone: () {
            if (part.isNotEmpty) _answers.add(part.join('\n'));
            unawaited(_answers.close());
          },
        );
    unawaited(_process.stderr.drain<void>());
  }

  // Its own group, so that a kill takes `lake` and Lean together.
  static Future<_Process> start(
    String binary,
    String lake,
    String project,
    Duration limit,
  ) async {
    final Process process;
    try {
      process = await Process.start('setsid', [
        lake,
        'env',
        binary,
      ], workingDirectory: project);
    } on ProcessException catch (error) {
      throw LeanCrash(error.message);
    }
    final made = _Process(process);
    final head = await made.ask({'cmd': 'import Mathlib'}, limit);
    if (head['env'] case final int env when !pythonTruthOf(head['messages'])) {
      return made..env = env;
    }
    await made.close();
    throw LeanCrash('import Mathlib failed in the REPL: ${reprOf(head)}');
  }

  final Process _process;
  final _answers = StreamController<String>();
  late final StreamIterator<String> _next = StreamIterator(_answers.stream);
  int env = 0;
  int checks = 0;

  Future<Json> ask(Json command, Duration limit) async {
    _process.stdin.write('${pythonJsonEncode(command)}\n\n');
    try {
      await _process.stdin.flush();
    } on IOException catch (error) {
      throw LeanCrash('$error');
    }
    final bool isThere;
    try {
      isThere = await _next.moveNext().timeout(limit);
    } on TimeoutException {
      await close();
      throw TimeoutException(
        'the Lean REPL took over ${limit.inSeconds} s',
        limit,
      );
    }
    if (!isThere) {
      throw LeanCrash('the Lean REPL exited (${await _process.exitCode})');
    }
    final text = _next.current;
    final Object? found;
    try {
      found = pythonJsonDecode(text);
    } on FormatException {
      throw LeanCrash(firstChars(text, 200));
    }
    return found is Json ? found : throw LeanCrash(firstChars(text, 200));
  }

  Future<void> close() async {
    Process.runSync('kill', ['-KILL', '--', '-${_process.pid}']);
    await _process.exitCode;
  }
}

/// The open Lean, if any.
class LeanRepl {
  /// The program [binary] in the Lake project [project].
  new({
    required this.binary,
    required this.project,
    this.idle = const Duration(minutes: 10),
    this.most = 400,
  });

  /// The program.
  final String binary;

  /// The folder of the Lake project that has Mathlib.
  final String project;

  /// It ends after this long without a check.
  final Duration idle;

  /// It ends after so many checks.
  final int most;

  _Process? _live;
  Timer? _timer;
  Future<void> _turn = Future.value();

  /// Whether the program is there.
  bool get isBuilt => File(binary).existsSync();

  Future<T> _alone<T>(Future<T> Function() body) async {
    final before = _turn;
    final mine = Completer<void>();
    _turn = mine.future;
    try {
      await before;
      _timer?.cancel();
      _timer = null;
      return await body();
    } finally {
      mine.complete();
    }
  }

  Future<void> _end() async {
    final live = _live;
    _live = null;
    await live?.close();
  }

  /// Ends it now.
  Future<void> stop() => _alone(_end);

  Future<Json> _ask(String lake, String body, Duration limit) async {
    try {
      if ((_live?.checks ?? 0) >= most) await _end();
      final live = _live ??= await _Process.start(binary, lake, project, limit);
      live.checks++;
      return await live.ask({'cmd': body, 'env': live.env}, limit);
    } on Exception {
      await _end();
      rethrow;
    } finally {
      _timer = Timer(idle, () => unawaited(stop()));
    }
  }

  /// What Lean says on [body], a text without imports: `severity`, `pos` and
  /// `data` of each message. A [LeanCrash] or a [TimeoutException] if it fails.
  Future<List<Json>> run(String body, String lake, Duration limit) async {
    final found = await _alone(() => _ask(lake, body, limit));
    final said = switch (found['messages']) {
      final List<Object?> all => [...all.whereType<Json>()],
      _ => <Json>[],
    };
    bool isOnSorry(Json one) => pythonStrOf(one['data']).contains('sorry');
    return [
      ...said,
      if (pythonTruthOf(found['sorries']) && !said.any(isOnSorry))
        {
          'severity': 'warning',
          'pos': {'line': 1, 'column': 0},
          'data': 'declaration uses `sorry`',
        },
    ];
  }
}
