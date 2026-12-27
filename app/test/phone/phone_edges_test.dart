// The rarer paths: a server that refuses, unreadable saved state, listens
// that move with the side.
import 'dart:async';
import 'dart:convert';

import 'package:crdt_sync/crdt_sync.dart' show InMemoryCredentialStore;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_queue.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/phone/phone_sessions.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/util/load_steps.dart';

import 'phone_rig.dart';

const _offline = "Failed host lookup: 'db'";
const _login = '/api/phone/login';
const _status = '/api/phone/status';
const _handover = '/api/phone/handover';

/// Times out [left] times before it names a backend, and can change it.
class _SlowClaude extends FakePhoneClaude {
  int left = 0;

  @override
  Future<PhoneBackend> backend(String name) async {
    if (left > 0) {
      left--;
      throw const PhoneClaudeException(PhoneClaudeException.timeout);
    }
    return await super.backend(name);
  }
}

PhoneMode _mode(
  Rig rig,
  PhoneClaude claude, {
  DateTime Function()? now,
  Duration pulseEvery = const Duration(seconds: 30),
}) => PhoneMode(
  kv: rig.kv,
  claude: claude,
  now: now,
  pulseEvery: pulseEvery,
  keepEvery: const Duration(minutes: 1),
  login: rig.mode.login,
  serve: rig.mode.serve,
);

void main() {
  // The sign-in test reaches the keystore's channel.
  TestWidgetsFlutterBinding.ensureInitialized();
  RequestBody start() => RequestBody.sessionStart(subject: 'maths');

  test('the app hands its own sign-in to the server', () async {
    final before = PhoneClaude.instance;
    PhoneClaude.instance = FakePhoneClaude();
    addTearDown(() => PhoneClaude.instance = before);
    // An empty keystore: no kept key to unlock with.
    const keystore = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // The setter is apart from the tear down that undoes it.
    // ignore: cascade_invocations
    messenger.setMockMethodCallHandler(keystore, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(keystore, null));
    final sent = <String>[];
    final s = await TutorServices.open(
      const FirebaseConfig(
        apiKey: 'k',
        databaseUrl: 'https://db',
        syncUid: 'u',
        serverClientId: '',
      ),
      store: InMemoryCredentialStore(),
      kv: MemoryKv(),
      httpClient: MockClient((request) async {
        if (request.url.path == _login) sent.add(request.body);
        return http.Response('null', 200);
      }),
    );
    expect(await s.phone!.start(), isNotNull);
    final body = jsonDecode(sent.single) as Json;
    expect(body['database_url'], 'https://db');
    // Signed out: an empty token, and no key.
    expect(body['id_token'], '');
    expect(body['key'], isNull);
  });

  test('a token with unreadable claims has no end', () {
    const login = PhoneLogin(databaseUrl: 'd', idToken: 'a.!!.c', key: null);
    expect(login.expiresAtMs, 0);
  });

  test('a dropped call is gone, and junk reads as empty', () async {
    final rig = Rig();
    final server = (await rig.mode.start())!;
    rig.statusBody = 'not json';
    expect((await server.status()).pending, 0);
    rig.phoneDrops.add(_status);
    await expectLater(
      server.status(),
      throwsA(
        isA<PhoneServerException>().having((e) => e.gone, 'gone', isTrue),
      ),
    );
  });

  test('a refused login leaves the request queued', () async {
    final rig = Rig()..phoneStatus[_login] = 500;
    expect(await rig.mode.start(), isNull);
    expect(rig.mode.problem.value, PhoneMode.serverProblem);
  });

  test('a slow first start is asked again', () async {
    final rig = Rig();
    final claude = _SlowClaude()..left = 2;
    expect(await _mode(rig, claude).start(), isNotNull);
    final never = _SlowClaude()..left = PhoneMode.startTries;
    final mode = _mode(rig, never);
    expect(await mode.start(), isNull);
    expect(mode.problem.value, PhoneClaudeException.timeout);
  });

  test('the beat starts a lost server and keeps the backend', () async {
    final rig = Rig();
    final claude = _SlowClaude();
    var now = DateTime.utc(2026);
    final mode = _mode(
      rig,
      claude,
      now: () => now,
      pulseEvery: const Duration(milliseconds: 10),
    );
    await mode.start();
    await mode.use();
    mode.lost(mode.server!);
    await pause(40);
    expect(mode.server, isNotNull);
    // Asking claude-phone again fails: the server stays.
    final kept = mode.server;
    claude.error = const PhoneClaudeException('not_set_up');
    now = now.add(const Duration(minutes: 2));
    await pause(40);
    expect(mode.server, same(kept));
    claude.error = null;
    await mode.release();
    expect(mode.side.value, PhoneSide.pc);
  });

  test('a failed handover leaves the work owed', () async {
    final rig = Rig()
      ..pending = 1
      ..phoneStatus[_handover] = 401;
    await rig.mode.start();
    await rig.mode.use();
    expect(await rig.mode.release(), isFalse);
    expect(rig.mode.side.value, PhoneSide.pc);
    expect(rig.mode.server, isNull);
  });

  test('a status that keeps failing keeps the flag', () async {
    final rig = Rig()..phoneStatus[_status] = 401;
    await rig.kv.set(PhoneMode.pendingKey, '1');
    await rig.mode.flushUnsent();
    expect(await rig.mode.owes, isTrue);
  });

  test('work still owed at app start is watched for', () async {
    final rig = Rig()..pending = 1;
    await rig.kv.set(PhoneMode.pendingKey, '1');
    await rig.relay.resume();
    expect(await rig.mode.owes, isTrue);
    rig.pending = 0;
    await rig.pcBeats();
    await pause(60);
    expect(await rig.mode.owes, isFalse);
  });

  test('a second request on the phone goes straight there', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    rig.relay.send(start()).listen((_) {});
    await pause(50);
    final puts = rig.pcCalls.where((c) => c.startsWith('PUT')).length;
    rig.relay.send(RequestBody.message(phoneSid, 'hi')).listen((_) {});
    await pause(50);
    expect(rig.phoneRequests, hasLength(2));
    expect(rig.pcCalls.where((c) => c.startsWith('PUT')), hasLength(puts));
  });

  test('an error while routing reaches the screen', () async {
    final rig = Rig()..kv.broken = true;
    await expectLater(rig.relay.send(start()), emitsError(isStateError));
  });

  test('a message of a session the PC lost starts a new one', () async {
    final rig = Rig();
    rig.sessions.note(phoneSid, subject: 'maths', card: 'c1', back: true);
    final got = <RelayStatus>[];
    rig.relay.send(RequestBody.message(phoneSid, 'hi')).listen(got.add);
    await pause(30);
    rig.pcEndsBadly(rig.queue.keys.last, 'not_live');
    await pause(30);
    rig.pcEnds(rig.queue.keys.last, {'session': pcSid});
    await pause(30);
    rig.pcEnds(rig.queue.keys.last);
    await pause(30);
    expect(rig.pcRequests.map((r) => r['kind']), [
      'session_resume',
      'session_start',
      'message',
    ]);
    expect((got.last as RelayDone).data['session'], pcSid);
  });

  test('a lost session with no known subject is refused', () async {
    final rig = Rig();
    rig.sessions.note(phoneSid, back: true);
    final got = <RelayStatus>[];
    rig.relay.send(RequestBody.message(phoneSid, 'hi')).listen(got.add);
    await pause(30);
    rig.pcEndsBadly(rig.queue.keys.last, 'bad_request');
    await pause(30);
    expect((got.last as RelayFailed).code, 'not_live');
  });

  // The phone's server refuses to resume what it handed over, so the take-back
  // there is a new session.
  test('a take-back that ends on the phone stays there', () async {
    final rig = Rig();
    rig.sessions.note(phoneSid, subject: 'maths', back: true);
    rig.pcFails = (_) => _offline;
    rig.relay.send(RequestBody.message(phoneSid, 'hi')).listen((_) {});
    await pause(80);
    expect(rig.phoneRequests.map((r) => r['kind']), [
      'session_start',
      'message',
    ]);
  });

  test('the wait for the PC reports its steps', () async {
    final rig = Rig();
    final track = LoadTrack(Steps.tutorRequest)
      ..run(() => rig.relay.send(start()).listen((_) {}));
    await pause(30);
    expect(track.step, LoadStep.queue);
    final rid = rig.queue.keys.single;
    rig.pcStream.emit(
      Paths.request(rid),
      RtdbPut('/', {
        ...?rig.queue[rid],
        'claim': {
          'by': 'w',
          'lease_until': 1,
          'attempt': 1,
          'phase': 'thinking',
          'at': 1,
        },
      }),
    );
    await pause(30);
    expect(track.step, LoadStep.think);
  });

  test('leaving before the PUT ends is safe', () async {
    final rig = Rig();
    final sub = rig.relay.send(start()).listen((_) {});
    await sub.cancel();
    await pause(30);
    expect(rig.queue, hasLength(1));
  });

  test('leaving while the phone starts, the PC claims first', () async {
    final rig = Rig()..claimBeforeDelete = true;
    rig.claude.gate = Completer<void>();
    final sub = rig.relay.send(start()).listen((_) {});
    await pause(30);
    await rig.pcGone();
    await sub.cancel();
    rig.claude.gate!.complete();
    await pause(50);
    expect(rig.phoneRequests, isEmpty);
    expect(rig.queue, hasLength(1));
  });

  test('a request given to the phone waits for a handover', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    final pending = rig.relay.prepare(start());
    rig.relay.resend(pending).listen((_) {});
    await pause(50);
    rig
      ..pcFails = ((_) => null)
      ..holdHandover = Completer<void>();
    await rig.pcBeats();
    rig.relay.resend(pending).listen((_) {});
    await pause(30);
    expect(rig.phoneRequests, hasLength(1));
    rig.holdHandover!.complete();
    await pause(50);
    expect(rig.phoneRequests, hasLength(2));
  });

  test('a removal that cannot be checked is no removal', () async {
    final rig = Rig()..loseDeleteAnswer = true;
    var deleted = false;
    rig.pcFails = (method) {
      if (method == 'DELETE') deleted = true;
      return method == 'GET' && deleted ? 'Connection reset' : null;
    };
    rig.relay.send(start()).listen((_) {});
    await pause(30);
    await rig.pcGone();
    await pause(80);
    expect(rig.phoneRequests, isEmpty);
  });

  test('unreadable saved requests are dropped', () async {
    final rig = Rig();
    await rig.kv.set(PhoneQueue.key, '{');
    expect(await rig.relay.queue.kept(), isEmpty);
    final next = Rig();
    await next.kv.set(PhoneQueue.key, '{"R": {"req": {"kind": 1}}}');
    expect(await next.relay.queue.kept(), isEmpty);
  });

  test('only the newest requests are kept', () async {
    final rig = Rig();
    for (var i = 0; i <= PhoneQueue.cap; i++) {
      await rig.relay.queue.keep(rig.relay.prepare(start()));
    }
    expect(await rig.relay.queue.kept(), hasLength(PhoneQueue.cap));
  });

  test('sessions are read back, and only the newest kept', () async {
    final rig = Rig();
    rig.sessions.note(pcSid, subject: 'maths', card: 'c1', free: true);
    rig.sessions.note(phoneSid, onPhone: true);
    await pause();
    final again = PhoneSessions(rig.kv);
    await again.load();
    expect(again.of(pcSid)!.card, 'c1');
    expect(again.of(pcSid)!.free, isTrue);
    expect(again.onPhone(phoneSid), isTrue);
    for (var i = 0; i < PhoneSessions.cap; i++) {
      again.note('s$i', subject: 'maths');
    }
    expect(again.of(pcSid), isNull);
    for (final junk in ['{', '[]', '{"s": 1}']) {
      final kv = MemoryKv();
      await kv.set(PhoneSessions.key, junk);
      final read = PhoneSessions(kv);
      await read.load();
      expect(read.of('s'), isNull);
    }
  });

  test('a request gone from the queue by another hand is not run', () async {
    final rig = Rig();
    rig.relay.send(start()).listen((_) {});
    await pause(30);
    expect(rig.queue, hasLength(1));
    // Not this app's removal: the PC may have run it and cleared it.
    rig.queue.clear();
    await rig.pcGone();
    await pause(50);
    expect(rig.phoneRequests, isEmpty);
    expect(await rig.kv.get(PhoneQueue.key), isNull);
  });

  test('learning more of a session does not move it', () async {
    final rig = Rig();
    rig.sessions.note(phoneSid, onPhone: true);
    rig.sessions.note(phoneSid, card: 'c1');
    expect(rig.sessions.onPhone(phoneSid), isTrue);
    await rig.sessions.takenBack();
    // Still owed to the PC's take-up after its subject is learned.
    rig.sessions.note(phoneSid, subject: 'maths');
    expect(rig.sessions.onPhone(phoneSid), isFalse);
    expect(rig.sessions.fromPhone(phoneSid), isTrue);
    expect(rig.sessions.of(phoneSid)!.card, 'c1');
    // The PC said where it runs: taken up.
    rig.sessions.note(phoneSid, onPhone: false);
    expect(rig.sessions.fromPhone(phoneSid), isFalse);
  });

  test('other listens stay with the PC', () async {
    final rig = Rig();
    final sub = rig.stream.listen(Paths.workers).listen((_) {});
    expect(rig.pcStream.openPaths, [Paths.workers]);
    await sub.cancel();
  });

  test('a session listen follows the side that has it', () async {
    final rig = Rig();
    const path = '${Paths.root}/sessions/$phoneSid';
    final got = <RtdbEvent>[];
    final sub = rig.stream.listen(path).listen(got.add);
    rig.pcStream.emit(
      path,
      const RtdbPut('/', {
        'meta': {
          'subject': 'maths',
          'card': {'id': 'c1'},
        },
      }),
    );
    await pause();
    expect(got, hasLength(1));
    expect(rig.sessions.of(phoneSid)!.card, 'c1');
    await rig.mode.start();
    await rig.mode.use();
    rig.sessions.note(phoneSid, onPhone: true);
    await pause(30);
    expect(rig.pcStream.openPaths, isEmpty);
    expect(rig.phoneCalls.last.url.path, startsWith('/api/mirror/'));
    await sub.cancel();
    await rig.mode.release();
  });
}
