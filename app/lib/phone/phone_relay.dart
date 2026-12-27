/// Requests with a second side: the PC first; when it cannot be reached, the
/// server on this phone. A request is never run twice: it goes to the phone
/// only when it never left, or after it was removed unclaimed from the queue.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tutor/model/request.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_follow.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_queue.dart';
import 'package:tutor/phone/phone_send.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/phone/phone_sessions.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/error_text.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/util/load_steps.dart';

export 'package:tutor/phone/phone_send.dart'
    show SendWatch, neverLeft, phoneKinds;

/// [RequestRelay] (its [stream] and [client] are the PC's) with the phone as
/// the second side.
class PhoneRelay extends RequestRelay {
  /// Creates it.
  new({
    required super.client,
    required super.stream,
    required super.dev,
    required super.ulid,
    required this.mode,
    required this.sessions,
    this.sends,
    this.patience = const Duration(minutes: 2),
    this.retryBack = const Duration(seconds: 30),
    super.now,
  }) : pcPresence = PresenceWatcher(stream) {
    pcPresence.state.addListener(_onPresence);
    mode.onSynced = sessions.takenBack;
  }

  /// Who has which request.
  late final PhoneQueue queue = PhoneQueue(client, mode.kv, _atPhone);

  /// Who serves.
  final PhoneMode mode;

  /// Whose each session is.
  final PhoneSessions sessions;

  /// What [client] sends through (null in a test without retries).
  final SendWatch? sends;

  /// How long a request stays unclaimed before the phone is tried.
  final Duration patience;

  /// How long until a refused handover is tried again.
  final Duration retryBack;

  /// The PC's own beat, also while the app listens to the phone.
  final PresenceWatcher pcPresence;

  // Rids given to the phone.
  final Set<String> _atPhone = {};
  // A session that could not continue, and the one that replaced it.
  final Map<String, String> _moved = {};
  // The new sessions asked for that have no result yet.
  final Map<String, PendingRequest> _starts = {};
  int _phoneBusy = 0;
  int _pcBusy = 0;
  // The phone holds work a handover has not sent yet.
  bool _owing = false;
  Timer? _retry;

  bool get _onPhone => mode.side.value == PhoneSide.phone;

  // A phone kind runs to its end also when its screen stops listening: a
  // request taken from the queue has no other way to an answer.
  @override
  Stream<RelayStatus> resend(PendingRequest pending) {
    if (!phoneKinds.contains(pending.req.kind)) return super.resend(pending);
    final leaving = Leaving();
    late final StreamController<RelayStatus> out;
    out = StreamController<RelayStatus>(
      onListen: () {
        _route(pending, leaving).listen(
          (status) {
            if (!leaving.left) out.add(status);
          },
          onError: (Object error, StackTrace stack) {
            if (!leaving.left) out.addError(error, stack);
          },
          onDone: () => unawaited(out.close()),
        );
      },
      onCancel: leaving.leave,
    );
    return out.stream;
  }

  Stream<RelayStatus> _route(PendingRequest pending, Leaving leaving) async* {
    final kind = pending.req.kind;
    final rid = pending.rid;
    if (_atPhone.contains(rid)) {
      yield* _viaPhone(pending);
      return;
    }
    await sessions.load();
    // A handover in flight ends first: it may take the session back.
    while (mode.handing != null) {
      await mode.handing;
    }
    final named = pending.req.body['session'];
    var sid = named is String ? _moved[named] ?? named : null;
    // A free model chat runs on the PC only.
    final free =
        pending.req.body['free'] == true ||
        (sid != null && (sessions.of(sid)?.free ?? false));
    if (free ||
        (ownSessionOnly.contains(kind) &&
            sid != null &&
            !sessions.fromPhone(sid))) {
      // It waits for the PC.
      yield* _viaPc(pending, leaving, moved: false, stays: true);
      return;
    }
    if (_onPhone && await queue.takeUnsent(pending)) {
      yield* _viaPhone(pending);
      return;
    }
    // Back on the PC: it has to take the phone's session up first.
    if (sid != null &&
        sessions.fromPhone(sid) &&
        kind != RequestKind.sessionResume) {
      Stream<RelayStatus> onPc(PendingRequest p) => _route(p, leaving);
      final status = await _last(onPc(prepare(RequestBody.sessionResume(sid))));
      // Refused as not there (else the failure is the answer).
      if (status is RelayFailed &&
          const {'not_live', 'bad_request'}.contains(status.code)) {
        // Stop and card done mean that session, never a new one.
        if (ownSessionOnly.contains(kind)) {
          yield status;
          return;
        }
        final started = await _newSession(sid, kind, onPc);
        if (started is! RelayDone || kind != RequestKind.message) {
          yield started;
          return;
        }
        sid = started.data['session'] as String?;
      } else if (status is! RelayDone) {
        yield status;
        return;
      }
      if (_onPhone) {
        yield* _viaPhone(pending);
        return;
      }
    }
    yield* _viaPc(_naming(pending, sid), leaving, moved: sid != named);
  }

  Future<RelayStatus> _last(Stream<RelayStatus> statuses) async {
    RelayStatus last = const RelayQueued();
    await for (final status in statuses) {
      last = status;
    }
    return last;
  }

  PendingRequest _naming(PendingRequest pending, String? sid) {
    final req = pending.req;
    if (sid == null || req.body['session'] == sid) return pending;
    return PendingRequest(
      pending.rid,
      RequestReq(
        kind: req.kind,
        dev: req.dev,
        sentAt: req.sentAt,
        created: req.created,
        body: {...req.body, 'session': sid},
      ),
    );
  }

  // Tells the screen to follow the session that replaced its own.
  RelayStatus _telling(RelayStatus status, String? sid) =>
      status is RelayDone && sid != null
      ? RelayDone({...status.data, 'session': sid})
      : status;

  /// A new session on the card of [old], on the side [run] sends to.
  Future<RelayStatus> _newSession(
    String old,
    RequestKind kind,
    Stream<RelayStatus> Function(PendingRequest) run,
  ) async {
    final seen = sessions.of(old);
    final subject = seen?.subject;
    if (subject == null) {
      return RelayFailed(
        code: 'not_live',
        text: kindText('err_not_live', null),
      );
    }
    final card = kind == RequestKind.next ? null : seen?.card;
    // Until it has a result, a retry asks for the same session again.
    final key = '${mode.side.value.name} $old ${card ?? ''}';
    final request = _starts.putIfAbsent(
      key,
      () => prepare(RequestBody.sessionStart(subject: subject, card: card)),
    );
    final status = await _last(run(request));
    if (status is RelayDone || status is RelayFailed) _starts.remove(key);
    if (status is RelayDone) {
      final sid = status.data['session'];
      if (sid is String) _moved[old] = sid;
    }
    return status;
  }

  /// [stays]: never moved to the phone.
  Stream<RelayStatus> _viaPc(
    PendingRequest pending,
    Leaving leaving, {
    required bool moved,
    bool stays = false,
  }) {
    final rid = pending.rid;
    final track = LoadTrack.current;
    final named = moved ? pending.req.body['session'] as String? : null;
    late final StreamController<RelayStatus> out;
    StreamSubscription<RelayStatus>? sub;
    Timer? unclaimed;
    VoidCallback? watching;
    late final Zone zone;
    var over = false;
    var trying = false;
    var taken = false;
    // Nothing to do but wait for the PC: leaving may end it.
    var idle = false;

    void tell(RelayStatus status) {
      if (!over) out.add(status);
    }

    void stopWaiting() {
      unclaimed?.cancel();
      final listener = watching;
      if (listener != null) pcPresence.state.removeListener(listener);
      watching = null;
    }

    void finish() {
      if (over) return;
      over = true;
      stopWaiting();
      unawaited(sub?.cancel());
      _pcBusy--;
      _rest();
      unawaited(out.close());
    }

    Future<void> onPhone() async {
      idle = false;
      stopWaiting();
      await sub?.cancel();
      await _viaPhone(pending).forEach(tell);
      finish();
    }

    late final void Function(Duration) arm;

    // The request stays queued for the PC while the phone starts.
    Future<void> tryPhone() async {
      if (stays || trying || over) return;
      trying = true;
      stopWaiting();
      if (await mode.start() == null || over) return;
      idle = false;
      if (await queue.take(pending)) {
        await onPhone();
        return;
      }
      idle = true;
      if (leaving.left) {
        finish();
      } else if (!taken && !over) {
        // Perhaps only the network just now: tried again while unclaimed.
        trying = false;
        arm(retryBack);
      }
    }

    // A PC that beats is only busy: the request stays its own.
    arm = (wait) => unclaimed = Timer(wait, () {
      if (pcPresence.state.value == PcPresence.online) {
        arm(wait);
      } else {
        unawaited(tryPhone());
      }
    });

    Future<void> run() async {
      final bool sent;
      try {
        sent = await queue.put(pending, sends);
      } on Object catch (error) {
        // `on Object`, as the base class: all of it means "not sent". The
        // phone is asked first: without it the request stays queued.
        if (!stays && await mode.start() != null && await queue.take(pending)) {
          await onPhone();
          return;
        }
        tell(RelayNotSent(error));
        finish();
        return;
      }
      if (!sent || _atPhone.contains(rid)) {
        await onPhone();
        return;
      }
      if (leaving.left) {
        finish();
        return;
      }
      idle = true;
      track?.at(LoadStep.queue);
      pcPresence.start();
      sub = watch(rid).listen((status) {
        if (status case RelayWorking(:final phase)) {
          track?.reach(Steps.ofPhase(phase) ?? LoadStep.claim);
        }
        if (status is! RelayQueued) {
          taken = true;
          // The PC serves: an old failure of the phone says nothing now.
          mode.problem.value = null;
          stopWaiting();
        }
        if (status is RelayDone) _learn(pending, status, onPhone: false);
        unawaited(queue.settle(rid, status));
        tell(_telling(status, named));
      }, onDone: finish);
      if (stays) return;
      arm(patience);
      watching = () {
        if (pcPresence.state.value == PcPresence.offline) {
          // In the zone of the wait, which the phone's steps are told to.
          zone.run(() => unawaited(tryPhone()));
        }
      };
      pcPresence.state.addListener(watching!);
      watching!();
    }

    out = StreamController<RelayStatus>(
      onListen: () {
        zone = Zone.current;
        _pcBusy++;
        unawaited(
          leaving.gone.then((_) {
            if (idle) finish();
          }),
        );
        unawaited(run());
      },
    );
    return out.stream;
  }

  Stream<RelayStatus> _viaPhone(PendingRequest pending) async* {
    _atPhone.add(pending.rid);
    while (mode.handing != null) {
      await mode.handing;
    }
    _phoneBusy++;
    try {
      if (await mode.start() == null) {
        yield const RelayNotSent(PhoneServerException('start'));
        return;
      }
      await mode.use();
      pcPresence.start();
      final named = pending.req.body['session'];
      var sid = named is String ? _moved[named] ?? named : null;
      if (sid != null &&
          !sessions.onPhone(sid) &&
          movable.contains(pending.req.kind)) {
        final started = await _newSession(
          sid,
          pending.req.kind,
          (p) => onPhoneServer(mode, p),
        );
        if (started is RelayDone) _learn(null, started, onPhone: true);
        if (started is! RelayDone || pending.req.kind != RequestKind.message) {
          await queue.settle(pending.rid, started);
          yield started;
          return;
        }
        sid = started.data['session'] as String?;
      }
      final request = _naming(pending, sid);
      // Kept as sent: after a restart it goes to the same session.
      if (!identical(request, pending)) await queue.keep(request);
      await for (final status in onPhoneServer(mode, request)) {
        if (status is RelayDone) _learn(request, status, onPhone: true);
        await queue.settle(pending.rid, status);
        yield _telling(status, sid == named ? null : sid);
      }
    } finally {
      _phoneBusy--;
      unawaited(_goBack());
    }
  }

  void _learn(
    PendingRequest? pending,
    RelayDone done, {
    required bool onPhone,
  }) {
    final sid = done.data['session'];
    final named = pending?.req.body['session'];
    final id = sid is String ? sid : (named is String ? named : null);
    if (id == null) return;
    final body = pending?.req.body;
    final subject = body?['subject'];
    final card = body?['card'];
    sessions.note(
      id,
      subject: subject is String ? subject : null,
      card: card is String ? card : null,
      free: body?['free'] == true ? true : null,
      onPhone: onPhone,
    );
  }

  void _onPresence() => unawaited(_goBack());

  /// At app start: what the last run left on the phone goes on.
  Future<void> resume() async {
    await sessions.load();
    await mode.flushUnsent();
    if (await mode.owes) {
      _owing = true;
      pcPresence.start();
    }
    for (final pending in await queue.kept()) {
      // The result lands in the session; no screen waits for it.
      resend(pending).listen((_) {});
    }
  }

  // The PC beats again and no phone reply runs: hand over, and again later
  // while something is still unsent.
  Future<void> _goBack() async {
    if ((!_onPhone && !_owing) ||
        _phoneBusy > 0 ||
        pcPresence.state.value != PcPresence.online) {
      _rest();
      return;
    }
    _retry?.cancel();
    _owing = !await mode.release(busy: () => _phoneBusy > 0);
    if (_owing) {
      _retry = Timer(retryBack, () => unawaited(_goBack()));
    } else {
      _rest();
    }
  }

  // Nothing waits and the PC serves: no need to listen to its beat.
  void _rest() {
    if (!_onPhone && !_owing && _pcBusy == 0 && _phoneBusy == 0) {
      _retry?.cancel();
      unawaited(pcPresence.stop());
    }
  }
}
