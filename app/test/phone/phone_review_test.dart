// The review findings of the first phone build, one test each.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_queue.dart';
import 'package:tutor/relay/error_text.dart';
import 'package:tutor/relay/request_relay.dart';

import 'phone_rig.dart';

const _offline = "Failed host lookup: 'db'";

void main() {
  RequestBody start() => RequestBody.sessionStart(subject: 'maths');

  Iterable<String> routes(Rig rig) => rig.phoneBodies.map((e) => e.$1);

  test('stop of a session the PC refuses starts no new one', () async {
    final rig = Rig();
    rig.sessions.note(phoneSid, subject: 'maths', card: 'c1', onPhone: true);
    final got = <RelayStatus>[];
    rig.relay.send(RequestBody.stop(phoneSid)).listen(got.add);
    await pause(30);
    final rid = rig.queue.keys.single;
    rig.pcEndsBadly(rid, 'not_live');
    await pause(30);
    expect((got.last as RelayFailed).code, 'not_live');
    expect(rig.pcRequests.map((r) => r['kind']), ['session_resume']);
  });

  test('a synced handover gives every session back to the PC', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    rig.relay.send(start()).listen((_) {});
    await pause(50);
    expect(rig.sessions.onPhone(phoneSid), isTrue);
    rig.pcFails = (_) => null;
    await rig.pcBeats();
    await pause(50);
    expect(rig.sessions.onPhone(phoneSid), isFalse);
  });

  test('unsent work is handed over again while the PC is there', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..pending = 1;
    rig.relay.send(start()).listen((_) {});
    await pause(50);
    rig.pcFails = (_) => null;
    await rig.pcBeats();
    await pause(50);
    expect(rig.mode.side.value, PhoneSide.pc);
    expect(await rig.mode.owes, isTrue);
    rig.pending = 0;
    await pause(60);
    expect(await rig.mode.owes, isFalse);
    expect(rig.sessions.onPhone(phoneSid), isFalse);
  });

  test('a login with no readable end is sent again', () async {
    final rig = Rig()..token = '';
    await rig.mode.start();
    await rig.mode.start();
    expect(routes(rig).where((r) => r == '/api/phone/login'), hasLength(2));
  });

  test('a free chat waits for the PC', () async {
    final rig = Rig();
    rig.relay
        .send(RequestBody.sessionStart(subject: 'maths', free: true))
        .listen((_) {});
    await pause(30);
    await rig.pcGone();
    await pause(50);
    expect(rig.queue, hasLength(1));
    expect(rig.phoneCalls, isEmpty);
    rig.sessions.note(pcSid, free: true);
    rig.relay.send(RequestBody.message(pcSid, 'hi')).listen((_) {});
    await pause(50);
    expect(rig.queue, hasLength(2));
    expect(rig.phoneCalls, isEmpty);
  });

  test('phone refusals have their own words', () {
    for (final (code, reason) in [
      ('claude_unavailable', 'not_logged_in'),
      ('bad_request', 'needs_pc'),
      ('not_live', 'handover'),
    ]) {
      final status = statusOf({
        'result': {'ok': false, 'at': 1, 'code': code, 'reason': reason},
      });
      expect((status as RelayFailed).text, phoneRefusalText(code, reason));
      expect(status.text, isNotNull);
    }
  });

  test('a request taken for the phone outlives the app', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..phoneSilent = true;
    final pending = rig.relay.prepare(start());
    rig.relay.resend(pending).listen((_) {});
    await pause(50);
    expect(await rig.kv.get(PhoneQueue.key), contains(pending.rid));

    // The next run: the same kv, a new relay.
    final next = Rig()..pcFails = ((_) => _offline);
    await next.kv.set(PhoneQueue.key, (await rig.kv.get(PhoneQueue.key))!);
    await next.relay.resume();
    await pause(80);
    expect(next.phoneRids, [pending.rid]);
    expect(next.pcCalls.where((c) => c.startsWith('PUT')), isEmpty);
    expect(await next.kv.get(PhoneQueue.key), isNull);
  });

  test('a PC that beats keeps an unclaimed request', () async {
    final rig = Rig(patience: const Duration(milliseconds: 20));
    rig.relay.send(start()).listen((_) {});
    // Queued first: a beat before the app listens is lost.
    await pause(5);
    await rig.pcBeats();
    await pause(80);
    expect(rig.queue, hasLength(1));
    expect(rig.phoneCalls, isEmpty);
  });

  test('a lost answer to the withdrawal loses nothing', () async {
    final rig = Rig()..loseDeleteAnswer = true;
    final got = <RelayStatus>[];
    rig.relay.send(start()).listen(got.add);
    await pause(30);
    await rig.pcGone();
    await pause(80);
    expect(got.last, isA<RelayDone>());
    expect(rig.queue, isEmpty);
    expect(rig.phoneRequests, hasLength(1));
  });

  test('a request during a handover waits and goes to the PC', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    rig.relay.send(start()).listen((_) {});
    await pause(50);
    rig
      ..pcFails = ((_) => null)
      ..holdHandover = Completer<void>();
    await rig.pcBeats();
    expect(rig.mode.handing, isNotNull);
    rig.relay.send(start()).listen((_) {});
    await pause(30);
    expect(rig.phoneRequests, hasLength(1));
    rig.holdHandover!.complete();
    await pause(50);
    expect(rig.phoneRequests, hasLength(1));
    expect(rig.queue, hasLength(1));
  });

  test('a handover without claude-phone leaves the work owed', () async {
    final rig = Rig()..claude.error = const PhoneClaudeException('not_set_up');
    await rig.kv.set(PhoneMode.pendingKey, '1');
    expect(await rig.mode.release(), isFalse);
    expect(rig.mode.side.value, PhoneSide.pc);
  });
}
