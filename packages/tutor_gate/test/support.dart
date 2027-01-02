/// A lock over a screen, a hold and a browser that only write down what they
/// are asked.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:tutor_gate/src/browser.dart';
import 'package:tutor_gate/src/gate_program.dart';
import 'package:tutor_gate/src/tutor_hold.dart';
import 'package:tutor_server/gate_window.dart' show GateProgress;

/// A monitor of this size at [left].
Monitor monitorOf(int width, int height, {int left = 0}) => (
  name: '$width',
  area: (left: left, top: 0, width: width, height: height),
  primary: left == 0,
);

/// Says yes to all.
class FakeScreen implements XScreen {
  /// The monitors.
  List<Monitor> on = [monitorOf(1366, 768)];

  /// What was asked, in order.
  final asked = <String>[];

  /// The places of the strip.
  final corners = <Area>[];

  /// Whether the lock has the keys and the mouse.
  bool held = false;

  @override
  List<Monitor>? monitors() => on;

  @override
  void cover({required bool raise}) => asked.add('cover');

  @override
  void raise() => asked.add('raise');

  @override
  bool grab() {
    asked.add('grab');
    return held = true;
  }

  @override
  void ungrab() {
    asked.add('ungrab');
    held = false;
  }

  @override
  void focus() => asked.add('focus');

  @override
  List<String> raisePrompts() => const [];

  @override
  void corner(Area area) {
    asked.add('corner');
    corners.add(area);
  }

  @override
  void hide() => asked.add('hide');
}

/// The consoles, which only write down what was asked.
VtSwitch quietVt(List<String> asked) => VtSwitch(
  run: (program, args) async {
    asked.add(program);
    return 'options:       srvrkeys:none\n';
  },
  devices: () => 'keyboard',
  warn: asked.add,
);

/// Holds until its stdin ends; `broken` makes it end at once.
const _hold = r'''
#!/bin/bash
own="$(/usr/bin/dirname "$0")"
if [[ "$1" == --check ]]; then [[ -e "$own/ready" ]]; exit; fi
echo "hold $* ${I3SOCK-none}" >> "$own/done"
[[ -e "$own/broken" ]] && exit 7
echo $$ > "$own/pid"
read -r
echo "let go" >> "$own/done"
''';

String _says(String name) =>
    '#!/bin/bash\n'
    'echo "$name \$*" >> "\$(/usr/bin/dirname "\$0")/done"\n';

/// The lock of one test.
class GateBench {
  /// With a browser, and with a hold that i3 is set up for.
  new({
    this.isDay = false,
    this.isProduction = true,
    bool hasHold = true,
    bool hasBrowser = true,
  }) {
    addTearDown(() => folder.deleteSync(recursive: true));
    ledger.writeAsStringSync('0');
    _program('exercise_hold', _hold.trimLeft());
    _program('i3-msg', _says('i3'));
    if (hasBrowser) _program('xdg-open', _says('browser'));
    if (hasHold) mark('ready');
  }

  /// Whether it is the lock of the day.
  final bool isDay;

  /// Whether it is for real.
  final bool isProduction;

  /// The programs, and what they have done.
  final Directory folder = Directory.systemTemp.createTempSync('tutor_gate');

  /// The X server.
  final screen = FakeScreen();

  /// The minutes of today.
  late final File ledger = File('${folder.path}/ledger');

  /// The size of the screen.
  (int, int) size = (1366, 768);

  /// The ways the program has ended: empty while it runs.
  final codes = <int>[];

  // Only the programs of this test: the real browser must stay shut.
  late final Map<String, String> _environment = {
    'PATH': folder.path,
    'I3SOCK': '/the/real/one',
  };

  void _program(String name, String text) {
    final file = File('${folder.path}/$name')..writeAsStringSync(text);
    Process.runSync('chmod', ['755', file.path]);
  }

  /// Makes the hold `ready` or `broken`.
  void mark(String name) => File('${folder.path}/$name').createSync();

  /// What the programs have done, in order.
  List<String> get done {
    final file = File('${folder.path}/done');
    return file.existsSync() ? file.readAsLinesSync() : const [];
  }

  /// Kills the hold, as a crash does.
  void killHold() => Process.killPid(
    int.parse(File('${folder.path}/pid').readAsStringSync()),
    ProcessSignal.sigkill,
  );

  /// Of a quota of 12; null for a file that is not a number.
  GateProgress? _read() => switch (int.tryParse(ledger.readAsStringSync())) {
    null => null,
    final minutes => (minutes: minutes, quota: 12, paid: minutes >= 12),
  };

  /// Starts the lock and shows it.
  Future<void> start(WidgetTester tester) async {
    final (width, height) = size;
    tester.view
      ..physicalSize = Size(width.toDouble(), height.toDouble())
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    screen.on = [monitorOf(width, height)];
    Widget? shown;
    final code = GateProgram(
      ledger: ledger.path,
      read: _read,
      hold: TutorHold(
        '${folder.path}/exercise_hold',
        environment: _environment,
      ),
      browser: Browser(_environment),
      isDay: isDay,
      isProduction: isProduction,
      screen: screen,
      vt: quietVt([]),
      runtimeDir: folder,
      takeTurn: (_) async => null,
      poll: const Duration(milliseconds: 20),
    ).run((_, app) => shown = app);
    unawaited(code.then(codes.add));
    await tester.pumpWidget(shown!);
    await settle(tester);
  }

  /// Draws until [isTrue], or for about 2 s.
  Future<void> until(WidgetTester tester, bool Function() isTrue) async {
    for (var i = 0; i < 40 && !isTrue(); i++) {
      await settle(tester);
    }
    expect(isTrue(), true);
  }

  /// Ends what still runs, so that no timer is left.
  Future<void> end(WidgetTester tester) async {
    ledger.writeAsStringSync('12');
    await until(tester, () => codes.isNotEmpty);
  }

  /// Lets files and programs answer, then draws.
  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }
}
