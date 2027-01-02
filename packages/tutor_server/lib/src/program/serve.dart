/// The server of the tutor: the page of this PC and the relay, in one process.
library;

import 'dart:async';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show SetupError;
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/program/relay_host.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/web/local_server.dart';
import 'package:tutor_server/src/web/web_app.dart';

/// What the command line says about a run.
typedef ServeOptions = ({int port, bool isFresh, bool hasRelay});

/// Whether something on this PC answers on [port].
Future<bool> isPortBusy(int port) async {
  try {
    (await Socket.connect(InternetAddress.loopbackIPv4, port)).destroy();
    return true;
  } on SocketException {
    return false;
  }
}

/// One run of the server.
class TutorRun {
  /// Of [parts], as [options] say.
  new(this.parts, this.options);

  /// What is on this PC.
  final TutorParts parts;

  /// What kuhy asked for.
  final ServeOptions options;

  final _serving = Serving();

  /// The lessons.
  late final Engine engine = parts.engineWith(
    (systemPrompt) => phasedSession(
      systemPrompt,
      setup: parts.setup,
      host: parts.host,
      local: parts.local,
      serving: _serving,
    ),
  );
  LocalServer? _server;
  RelayHost? _relay;

  /// The port that it serves on, once it is up.
  int get port => _server!.port;

  /// Goes on where the last run stopped, and then serves.
  Future<void> start() async {
    await engine.pay.payToday();
    engine.recordModules();
    if (!options.isFresh && await engine.resumeLatest()) {
      parts.warn('resumed session ${engine.live?.talk.sessionId}');
    }
    final relay = _relay = options.hasRelay ? await _connected() : null;
    final server = _server = LocalServer(
      engine: engine,
      web: WebApp.ofUser(
        repo: parts.repo,
        warn: parts.warn,
        environment: parts.environment,
      ),
      images: parts.images.folder,
      diagrams: parts.diagrams.folder,
      signed: parts.signed,
      warn: parts.warn,
      page: relay?.page,
    );
    await server.start(port: options.port);
    relay?.start();
    if (relay != null) parts.warn('tutor: Firebase relay enabled');
    parts.warn('tutor: http://127.0.0.1:${server.port}/app/');
  }

  /// The relay; null if this PC was never signed in, as the page can do
  /// without it.
  Future<RelayHost?> _connected() async {
    try {
      final tree = await connectTree(environment: parts.environment);
      return RelayHost(
        parts,
        engine,
        LocalFirst(tree.client, now: secondsNow, log: parts.log),
        serving: _serving,
        name: await workerId(parts.data),
      );
    } on SetupError catch (error) {
      parts.warn('no relay, only the page on this PC: $error');
      return null;
    }
  }

  /// Lets the request that runs end, and ends what was started.
  Future<void> stop() async {
    await _relay?.stop();
    await _server?.stop();
    await engine.close();
    await parts.close();
  }
}

/// Serves until the user or systemd stops it; gives the exit code.
///
/// An error that nothing waits for goes to the log and ends nothing.
Future<int> serveTutor(TutorParts parts, ServeOptions options) async {
  if (await isPortBusy(options.port)) {
    parts.warn(
      'port ${options.port} is already in use; pick another with --port',
    );
    return 1;
  }
  final ended = Completer<int>();
  final work = runZonedGuarded(() async {
    final run = TutorRun(parts, options);
    final asked = Completer<void>();
    final signals = [
      for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint])
        signal.watch().listen((_) {
          if (!asked.isCompleted) asked.complete();
        }),
    ];
    var code = 0;
    try {
      await run.start();
      await asked.future;
    } on Object catch (error, trace) {
      parts.warn('the tutor cannot start: $error\n$trace');
      code = 1;
    }
    try {
      await run.stop();
    } on Object catch (error, trace) {
      parts.warn('the tutor stopped with an error: $error\n$trace');
    }
    for (final one in signals) {
      await one.cancel();
    }
    ended.complete(code);
  }, (error, trace) => parts.warn('nothing waited for: $error\n$trace'));
  if (work != null) unawaited(work);
  return await ended.future;
}
