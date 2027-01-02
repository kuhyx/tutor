/// Files a model call that failed on the board of app errors, once.
///
/// - The sandbox of the model does not start: its scripts name themselves on
///   stderr. Each call fails until the PC is fixed, so the entry and a toast
///   (an icon, no words) come once, until a call works again.
/// - Any other failure is filed without a toast. An outage is no fault, and
///   neither is a program that ends because the PC shuts down.
///
/// A server on a copy of the data, or one that talks to a stub, only logs.
library;

import 'dart:async';
import 'dart:io';

import 'package:gatelock/gatelock.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/python_text.dart';

/// The program gave up on the structured answer of the model.
const schemaMark = 'error_max_structured_output_retries';

/// The turn ended without a structured answer.
const noOutputMark = 'no structured output';

const _sandboxKind = 'model.sandbox';
const _errorKind = 'model.error';
const _sandboxMarks = ['tutor_model_netfence', 'tutor_model_sandbox'];
const _mostDetail = 120;

/// Whether this is the live server: no copy of the data, no stub of the API.
bool isLiveServer(Map<String, String> environment) =>
    (environment['TUTOR_DATA'] ?? '').isEmpty &&
    (environment['ANTHROPIC_BASE_URL'] ?? '').isEmpty;

/// Whether the PC shuts down or restarts; false where systemd cannot tell.
bool isPcStopping(void Function(String) warn) {
  try {
    final said = Process.runSync('timeout', [
      '2',
      'systemctl',
      'is-system-running',
    ]);
    return '${said.stdout}'.trim() == 'stopping';
  } on ProcessException catch (error) {
    warn('cannot tell whether the PC is stopping: $error');
    return false;
  }
}

/// A restart icon on the desktop, without words.
Future<void> showRestartToast(void Function(String) warn) async {
  try {
    await Process.run('timeout', [
      '10', 'notify-send', '-a', 'tutor', '-u', 'critical', //
      '-i', 'system-reboot', '⟳',
    ]);
  } on ProcessException catch (error) {
    warn('the toast of the sandbox was not shown: $error');
  }
}

/// Files the faults of the model calls of one server.
class ModelFaults {
  /// To [reporter]; without one they are only logged.
  new({
    required this.warn,
    this.reporter,
    Future<void> Function()? toast,
    bool Function()? isStopping,
  }) : _toast = toast ?? (() => showRestartToast(warn)),
       _isStopping = isStopping ?? (() => isPcStopping(warn));

  /// For the server with this [environment].
  factory of(
    Map<String, String> environment, {
    required void Function(String) warn,
  }) => ModelFaults(
    warn: warn,
    reporter: isLiveServer(environment)
        ? ErrorReporter(
            app: 'tutor',
            repo: 'kuhyx/tutor',
            spool: defaultSpool(environment),
            warn: warn,
          )
        : null,
  );

  /// Where the faults go.
  final ErrorReporter? reporter;

  /// Gets one text for each fault.
  final void Function(String) warn;

  final Future<void> Function() _toast;
  final bool Function() _isStopping;
  bool _isSandboxDown = false;

  void _report(String kind, String text) {
    final to = reporter;
    to == null
        ? warn('model fault not filed (not the live server): $kind $text')
        : to.report(kind, text);
  }

  /// Looks at one line that the program wrote on stderr.
  void stderrLine(String line) {
    if (_isSandboxDown || !_sandboxMarks.any(line.contains)) return;
    _isSandboxDown = true;
    final text = pythonStrip(line);
    warn('the sandbox of the model did not start: $text');
    _report(_sandboxKind, 'SandboxStartError: $text');
    if (reporter != null) unawaited(_toast());
  }

  /// A model call failed with [error].
  void failed(Object error) {
    // The entry of the sandbox covers it, or it is an outage.
    if (_isSandboxDown || error is ClaudeUnavailable) return;
    final text = '$error';
    if (isFreeBackend && [schemaMark, noOutputMark].any(text.contains)) {
      warn('a free model wrote no good answer, not filed: $text');
      return;
    }
    if (_isStopping()) {
      warn('model fault not filed, the PC is stopping: $text');
      return;
    }
    final lines = pythonSplitLines(pythonStrip(text));
    final first = firstChars(lines.firstOrNull ?? '', _mostDetail);
    final type = '${error.runtimeType}';
    _report(_errorKind, first.isEmpty ? type : '$type: $first');
  }

  /// A model call worked: the next fault of the sandbox is a new one.
  void succeeded() => _isSandboxDown = false;
}
