/// Who serves the app: the PC, or tutor's server on this phone (in
/// claude-phone). Starting it, logging it in, handing its work over and
/// sending what is still unsent.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/util/load_steps.dart';

/// Where requests go.
enum PhoneSide {
  /// The PC, as always.
  pc,

  /// The server on this phone.
  phone,
}

/// The phone's server as the app holds it.
class PhoneMode {
  /// [login] makes what the server needs; [serve] makes the client of a
  /// started backend.
  new({
    required this.kv,
    required this.login,
    required this.serve,
    PhoneClaude? claude,
    DateTime Function()? now,
    this.pulseEvery = const Duration(seconds: 30),
    this.keepEvery = const Duration(minutes: 10),
  }) : _given = claude,
       _now = now ?? DateTime.now;

  /// Set while the phone may still hold work the PC has not got.
  static const pendingKey = 'phone.pending';

  /// The backend's name in claude-phone.
  static const backendName = 'tutor';

  /// A first start may take 15 minutes; one ask waits two.
  static const startTries = 8;

  /// The problem when the started server cannot be reached.
  static const serverProblem = 'server';

  /// How often the server is asked whether it still answers while it serves.
  final Duration pulseEvery;

  /// How often claude-phone is asked again while the phone serves: it stops a
  /// backend 30 minutes after it was last asked for.
  final Duration keepEvery;

  /// The device's own values.
  final KvStore kv;

  /// The sign-in to hand over; never kept here.
  final Future<PhoneLogin> Function() login;

  /// The client of a backend claude-phone started.
  final PhoneServer Function(PhoneBackend backend) serve;

  final PhoneClaude? _given;
  final DateTime Function() _now;

  PhoneClaude get _claude => _given ?? PhoneClaude.instance;

  /// Where requests go now.
  final ValueNotifier<PhoneSide> side = ValueNotifier(PhoneSide.pc);

  /// Why the phone could not serve: a `phone_claude` code or
  /// [serverProblem]; null when there is nothing to say (also when
  /// claude-phone is not installed).
  final ValueNotifier<String?> problem = ValueNotifier(null);

  /// True while the server is being started for a waiting request.
  final ValueNotifier<bool> starting = ValueNotifier(false);

  /// The server in use; a new one after the old one died.
  final ValueNotifier<PhoneServer?> serving = ValueNotifier(null);

  // The backend of [serving], and when claude-phone last named one.
  PhoneBackend? _at;
  DateTime? _asked;
  Timer? _pulse;
  bool _beating = false;
  int _misses = 0;
  // Who waits for the start in flight, and its step.
  final Set<LoadTrack> _waiting = {};
  LoadStep? _step;
  int _loginEnds = 0;
  Future<PhoneServer?>? _starting;

  /// The started server, if any.
  PhoneServer? get server => serving.value;

  /// The started and logged-in server; null when the phone cannot serve.
  /// [side] does not move: that is [use].
  Future<PhoneServer?> start() {
    final running = server;
    if (running != null && !_loginOld) return Future.syncValue(running);
    final track = LoadTrack.current;
    if (track != null && _waiting.add(track)) {
      if (_step case final step?) track.reach(step);
    }
    return _starting ??= _start().whenComplete(() {
      _starting = null;
      _step = null;
      _waiting.clear();
    });
  }

  void _tell(LoadStep step) {
    _step = step;
    for (final track in _waiting) {
      track.reach(step);
    }
  }

  /// From now on the phone serves [server].
  Future<void> use() async {
    side.value = PhoneSide.phone;
    _pulse ??= Timer.periodic(pulseEvery, (_) => unawaited(_beat()));
    await kv.set(pendingKey, '1');
  }

  /// [dead] no longer answers (a new start has a new token).
  void lost(PhoneServer dead) {
    if (identical(serving.value, dead)) serving.value = null;
  }

  Future<void> _beat() async {
    if (_beating || side.value != PhoneSide.phone) return;
    _beating = true;
    try {
      await _check();
    } finally {
      _beating = false;
    }
  }

  // Keeps the backend running, and replaces a server that died.
  Future<void> _check() async {
    final running = server;
    if (running == null) {
      await start();
      return;
    }
    final asked = _asked;
    if (asked != null && _now().difference(asked) >= keepEvery) {
      final before = _at;
      try {
        final now = await _backend();
        if (now.port != before?.port || now.token != before?.token) {
          lost(running);
          await start();
          return;
        }
      } on PhoneClaudeException catch (error) {
        debugPrint('phone: claude-phone says ${error.code}');
      }
    }
    try {
      await running.status();
      _misses = 0;
    } on PhoneServerException catch (error) {
      // 401: another server has the port. No answer: perhaps only busy.
      if (error.status != 401 && ++_misses < 2) return;
      _misses = 0;
      lost(running);
      await start();
    }
  }

  // A minute early; a login without a readable end (the app had no token
  // then) is always sent again.
  bool get _loginOld => _now().millisecondsSinceEpoch > _loginEnds - 60000;

  Future<PhoneServer?> _start() async {
    starting.value = true;
    try {
      final old = server;
      if (old != null && await _logIn(old)) return old;
      // Throws when claude-phone is not there: no step is shown then.
      await _claude.status();
      _tell(LoadStep.phoneStart);
      final next = serve(await _backend());
      _tell(LoadStep.phoneLogin);
      if (!await _logIn(next)) {
        problem.value = serverProblem;
        return null;
      }
      problem.value = null;
      return serving.value = next;
    } on PhoneClaudeException catch (error) {
      // The code only: a detail may quote what was sent.
      debugPrint('phone: claude-phone says ${error.code}');
      problem.value = error.code == PhoneClaudeException.notInstalled
          ? null
          : error.code;
      return null;
    } finally {
      starting.value = false;
    }
  }

  Future<bool> _logIn(PhoneServer server) async {
    try {
      final given = await login();
      await server.login(given);
      _loginEnds = given.expiresAtMs;
      return true;
    } on Exception catch (error) {
      // PhoneServerException hides the request; others: the type only.
      debugPrint('phone: login failed (${error.runtimeType})');
      lost(server);
      return false;
    }
  }

  Future<PhoneBackend> _backend() async {
    for (var tries = 1; ; tries++) {
      try {
        final backend = await _claude.backend(backendName);
        _asked = _now();
        return _at = backend;
      } on PhoneClaudeException catch (error) {
        if (error.code != PhoneClaudeException.timeout || tries >= startTries) {
          rethrow;
        }
      }
    }
  }

  /// Called once the PC has all the phone's work.
  Future<void> Function()? onSynced;

  /// The handover in flight; requests wait for it.
  Future<void>? handing;

  /// Whether the phone may still hold work the PC has not got.
  Future<bool> get owes async => await kv.get(pendingKey) != null;

  Future<bool>? _releasing;

  /// Hands the phone's work over and goes back to the PC. False when
  /// something is left for later: a reply still being written ([busy]), or
  /// work the PC has not got.
  Future<bool> release({bool Function()? busy}) =>
      _releasing ??= _release(busy).whenComplete(() => _releasing = null);

  Future<bool> _release(bool Function()? busy) async {
    if (side.value != PhoneSide.phone && !await owes) return true;
    // Also renews a login that ran out while nothing was asked.
    final running = await start();
    if (busy?.call() ?? false) return false;
    final done = Completer<void>();
    handing = done.future;
    try {
      if (running != null) {
        try {
          final result = await running.handover();
          if (result.synced) {
            await onSynced?.call();
            await _forgetIfSent(running);
          }
        } on PhoneServerException catch (error) {
          if (error.busy) return false;
          debugPrint('phone: handover failed ($error)');
          if (error.gone) lost(running);
        }
      }
      _pulse?.cancel();
      _pulse = null;
      side.value = PhoneSide.pc;
    } finally {
      handing = null;
      done.complete();
    }
    return !await owes;
  }

  /// Starts the server once more when the phone still holds unsent work.
  Future<void> flushUnsent() async {
    if (await kv.get(pendingKey) == null) return;
    var server = await start();
    if (server == null) return;
    try {
      await _forgetIfSent(server);
    } on PhoneServerException catch (error) {
      debugPrint('phone: status failed ($error)');
      if (!error.gone) return;
      // A server from before: claude-phone starts a new one.
      lost(server);
      server = await start();
      if (server == null) return;
      try {
        await _forgetIfSent(server);
      } on PhoneServerException catch (again) {
        // The flag stays: asked again at the next start.
        debugPrint('phone: status failed ($again)');
      }
    }
  }

  Future<void> _forgetIfSent(PhoneServer server) async {
    if ((await server.status()).pending == 0) await kv.remove(pendingKey);
  }
}
