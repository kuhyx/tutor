/// The lock of either version, over a home folder of its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gatelock_window/nested.dart';
import 'package:python_compat/python_compat.dart' show rowSignature;
import 'package:tutor_server/gate_window.dart';

/// The version of the lock.
enum Kind {
  /// `python -m tutor.gate`, as the way back starts it.
  python,

  /// The build of the checkout.
  dart;

  /// The other one.
  Kind get twin => this == python ? dart : python;
}

final Directory _tool = File.fromUri(Platform.script).parent;
final String _real = Platform.environment['HOME'] ?? '/root';

/// An afternoon: the lock of the day waits for a morning session before 11.
final DateTime _now = DateTime(2026, 12, 29, 14);

const _key = 'a key of this test';

// The same programs as on the PC, which write down what they were asked.
const _hold = r'''
#!/bin/bash
if [[ "$1" == --check ]]; then [[ -e "$HOME/ready" ]]; exit; fi
echo "hold" >> "$HOME/done"
echo $$ > "$HOME/hold.pid"
trap 'echo "let go" >> "$HOME/done"' EXIT
trap exit TERM
read -r
''';

String _says(String name) => '#!/bin/bash\necho "$name" >> "\$HOME/done"\n';

/// A home folder on that day, with a browser and a hold that only write.
class LockHome {
  /// Of a day without a minute; [repo] is a checkout with both builds in it.
  new(this.repo) {
    _write('key', _key);
    _write('bin/xdg-open', _says('browser'));
    _write('bin/i3-msg', _says('i3'));
    for (final place in [
      '.local/lib/leetcode-guard/current/hold/bin',
      'src/leetcode-guard/app/build/hold/bundle/bin',
    ]) {
      _write('$place/exercise_hold', _hold.trimLeft());
    }
    _write('ready', '');
    _write('side', '');
    learn(0);
  }

  /// The checkout.
  final String repo;

  /// The folder.
  final Directory folder = Directory.systemTemp.createTempSync('tutor_nested');

  final int _secondsBack = DateTime.now().difference(_now).inSeconds;
  final List<Map<String, Object?>> _rows = [];

  void _write(String name, String text) {
    final file = File('${folder.path}/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['755', file.path]);
  }

  LedgerPaths get _paths => LedgerPaths(
    folder: Directory('${folder.path}/data'),
    keyFile: File('${folder.path}/key'),
  );

  /// Writes a signed row with [minutes].
  void learn(int minutes) {
    final row = <String, Object?>{
      'kind': 'credit',
      'entry_id': 'nested-m${_rows.length}',
      'day': '${Day.of(_now)}',
      'detail': {
        'minutes': minutes,
        'ended_at': _now.millisecondsSinceEpoch / 1000,
      },
    };
    _rows.add(row..['hmac'] = rowSignature(row, utf8.encode(_key)));
    _write('data/ledger.part', jsonEncode({'entries': _rows}));
    // In one step: the lock may read it now.
    File('${folder.path}/data/ledger.part').renameSync(_paths.ledger.path);
  }

  /// The minutes that the day asks for.
  int get quota =>
      readProgress(_paths, Day.of(_now), warn: stderr.writeln)!.quota;

  /// Breaks the ledger; the next [learn] writes it whole.
  void breakLedger() => _paths.ledger.writeAsStringSync('{"entries": [');

  /// Takes the hold away.
  void dropHold() => File('${folder.path}/ready').deleteSync();

  /// Kills the hold, as a crash does.
  void killHold() => Process.killPid(
    int.parse(File('${folder.path}/hold.pid').readAsStringSync()),
    ProcessSignal.sigkill,
  );

  /// What the programs have done, in order.
  List<String> get done {
    final file = File('${folder.path}/done');
    return file.existsSync() ? file.readAsLinesSync() : const [];
  }

  /// Starts the lock on [display], by the script that the service runs. It gets
  /// nothing of this session, and no network.
  Future<LockRun> start(Kind kind, String display, List<String> flags) async =>
      LockRun._(
        await Process.start(
          'unshare',
          [
            '--map-root-user', '--mount', '--net', //
            '${_tool.path}/src/own_world.sh', _real, //
            '$repo/scripts/tutor_program.sh', 'gate', ...flags,
          ],
          includeParentEnvironment: false,
          environment: {
            'DISPLAY': display,
            'HOME': folder.path,
            'PYTHONUSERBASE': '$_real/.local',
            'TUTOR_DATA': '${folder.path}/data',
            'TUTOR_KEY': '${folder.path}/key',
            'TUTOR_SIDE_FILE':
                '${folder.path}/${kind == Kind.python ? 'side' : 'no_side'}',
            'XDG_RUNTIME_DIR': folder.path,
            'GATELOCK_RUNTIME_DIR': folder.path,
            'LC_ALL': 'C.UTF-8',
            'PATH': '${folder.path}/bin:/usr/bin',
            'PYTHONDONTWRITEBYTECODE': '1',
            // Not the `faketime` program: that one starts the lock as a child,
            // and a signal would end only the parent.
            'LD_PRELOAD': '/usr/lib/faketime/libfaketime.so.1',
            'FAKETIME': '-$_secondsBack',
            'FAKETIME_DONT_FAKE_MONOTONIC': '1',
          },
        ),
      );
}

/// A running lock, and what it has said.
class LockRun {
  new _(this._process) {
    for (final stream in [_process.stdout, _process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(said.add);
    }
    unawaited(_process.exitCode.then((code) => _code = code));
  }

  final Process _process;
  int? _code;

  /// All lines, of both streams.
  final List<String> said = [];

  /// The exit code, or minus the signal; null while it runs.
  int? get code => _code;

  /// Whether it runs.
  bool get runs => _code == null;

  /// Whether it ends within [limit].
  Future<bool> ends([Duration limit = const Duration(seconds: 20)]) =>
      becomes(() => !runs, limit: limit);

  /// Ends the program that holds the screen, as a crash does. The Python one
  /// is the command itself.
  Future<void> crash() async {
    final child = await Process.run('pgrep', [
      '-P', '${_process.pid}', '-f', 'gate/tutor_gate', //
    ]);
    final window = int.tryParse('${child.stdout}'.trim().split('\n').first);
    Process.killPid(window ?? _process.pid, ProcessSignal.sigkill);
  }

  /// Asks it to end.
  void stop([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}
