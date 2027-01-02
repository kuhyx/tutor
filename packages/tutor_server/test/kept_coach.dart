/// One fake coach that serves many calls.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/store.dart';

/// Keeps `fake_coach.py serve`, and shows each call as a process of its own.
class KeptCoach {
  new _(this._run)
    : _lines = StreamIterator(
        _run.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );

  final Process _run;
  final StreamIterator<String> _lines;
  Future<void> _last = Future.value();

  /// The one at the path [program], until the test ends.
  static Future<KeptCoach> start(String program) async {
    final run = await Process.start(program, ['serve']);
    final said = run.stderr.transform(utf8.decoder).join();
    final kept = KeptCoach._(run);
    addTearDown(() async {
      await run.stdin.close();
      expect(await run.exitCode, 0, reason: await said);
      await kept._lines.cancel();
    });
    return kept;
  }

  /// As `Process.start`, once the calls before this one have their answers.
  Future<Process> call(String program, List<String> words) async {
    final before = _last;
    final ended = Completer<void>();
    _last = ended.future;
    await before;
    _run.stdin.writeln(jsonEncode(words.last));
    final call = _Call();
    call._input.stream.listen(_run.stdin.add);
    unawaited(_serve(call).whenComplete(ended.complete));
    return call;
  }

  Future<void> _serve(_Call call) async {
    while (await _lines.moveNext()) {
      final line = _lines.current;
      call._output.add(utf8.encode('$line\n'));
      if (!(jsonDecode(line) as Json).containsKey('ask')) break;
    }
    // Who asked may have gone, and then nobody hears of the end.
    unawaited(call._output.close());
  }
}

class _Call implements Process {
  final _input = StreamController<List<int>>();
  final _output = StreamController<List<int>>();

  @override
  late final IOSink stdin = IOSink(_input);

  @override
  Stream<List<int>> get stdout => _output.stream;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  Future<int> get exitCode async => 0;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}
