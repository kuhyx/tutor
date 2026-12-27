import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/relay/request_relay.dart';

import 'phone_rig.dart';

const _offline = "Failed host lookup: 'db'";

void main() {
  /// Sends [body] and collects the statuses.
  Future<List<RelayStatus>> send(Rig rig, RequestBody body) async {
    final statuses = <RelayStatus>[];
    rig.relay.send(body).listen(statuses.add);
    await pause(50);
    return statuses;
  }

  test(
    'offline from the start: the phone answers, the PC gets no request',
    () async {
      final rig = Rig()..pcFails = ((_) => _offline);
      final got = await send(rig, RequestBody.sessionStart(subject: 'maths'));
      expect(got.last, isA<RelayDone>());
      expect(rig.phoneRequests, hasLength(1));
      expect(rig.queue, isEmpty);
      expect(rig.mode.side.value, PhoneSide.phone);
      expect(rig.sessions.onPhone(phoneSid), isTrue);
      expect(await rig.kv.get(PhoneMode.pendingKey), '1');
    },
  );

  test('a try that may have left is not repeated on the phone', () async {
    var tries = 0;
    final rig = Rig()
      ..pcFails = ((_) => tries++ == 0 ? 'Connection reset by peer' : _offline);
    final got = await send(rig, RequestBody.sessionStart(subject: 'maths'));
    expect(got.last, isA<RelayNotSent>());
    expect(rig.phoneRequests, isEmpty);
  });

  test('a lost answer: withdrawn from the queue, then the phone', () async {
    final rig = Rig();
    final pending = rig.relay.prepare(
      RequestBody.sessionStart(subject: 'maths'),
    );
    rig.queue[pending.rid] = {'req': pending.req.toJson()};
    rig.pcFails = (method) => method == 'PUT' ? 'Connection reset' : null;
    final got = await rig.relay.resend(pending).toList();
    expect(got.last, isA<RelayDone>());
    expect(rig.queue, isEmpty);
    expect(rig.phoneRequests, hasLength(1));
  });

  test('PC offline while queued: withdrawn, answered by the phone', () async {
    final rig = Rig();
    final got = await send(rig, RequestBody.sessionStart(subject: 'maths'));
    expect(rig.queue, hasLength(1));
    await rig.pcGone();
    await pause(50);
    expect(got.last, isA<RelayDone>());
    expect(rig.queue, isEmpty);
    expect(rig.phoneRequests, hasLength(1));
  });

  test('unclaimed for too long: the phone', () async {
    final rig = Rig(patience: const Duration(milliseconds: 20));
    final got = await send(rig, RequestBody.sessionStart(subject: 'maths'));
    await pause(50);
    expect(got.last, isA<RelayDone>());
    expect(rig.queue, isEmpty);
  });

  test('lost withdraw race: the PC claimed, the phone gets nothing', () async {
    final rig = Rig()..claimBeforeDelete = true;
    final got = <RelayStatus>[];
    final pending = rig.relay.prepare(
      RequestBody.sessionStart(subject: 'maths'),
    );
    rig.relay.resend(pending).listen(got.add);
    await pause(50);
    await rig.pcGone();
    await pause(100);
    expect(rig.phoneRequests, isEmpty);
    expect(rig.queue, contains(pending.rid));
    rig.pcEnds(pending.rid, {'session': pcSid});
    await pause();
    expect(got.last, isA<RelayDone>());
    expect(rig.sessions.onPhone(pcSid), isFalse);
  });

  test('a kind only the PC answers waits for it', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    final got = await send(rig, RequestBody.subjectNew('cars'));
    expect(got.last, isA<RelayNotSent>());
    expect(rig.phoneCalls, isEmpty);
  });

  test('claude-phone not installed: as without phone mode', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..claude.error = const PhoneClaudeException(
        PhoneClaudeException.notInstalled,
      );
    final got = await send(rig, RequestBody.sessionStart(subject: 'maths'));
    expect(got.last, isA<RelayNotSent>());
    expect(rig.mode.problem.value, isNull);
    expect(rig.mode.side.value, PhoneSide.pc);
  });

  test('not set up is told', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..claude.error = const PhoneClaudeException('not_set_up');
    await send(rig, RequestBody.sessionStart(subject: 'maths'));
    expect(rig.mode.problem.value, 'not_set_up');
  });

  test('a message to a PC session starts one on the same card', () async {
    final rig = Rig()..pcFails = ((_) => _offline);
    rig.sessions.note(pcSid, subject: 'maths', card: 'c1');
    final got = await send(rig, RequestBody.message(pcSid, 'hi'));
    expect((got.last as RelayDone).data['session'], phoneSid);
    final [start, message] = rig.phoneRequests;
    expect(start['kind'], 'session_start');
    expect('$start', allOf(contains('maths'), contains('c1')));
    expect('$message', contains(phoneSid));
  });

  test(
    'the PC beats again: handover, then the phone session is resumed',
    () async {
      final rig = Rig()..pcFails = ((_) => _offline);
      await send(rig, RequestBody.sessionStart(subject: 'maths'));
      rig.pcFails = (_) => null;
      await rig.pcBeats();
      await pause(50);
      expect(rig.mode.side.value, PhoneSide.pc);
      expect(rig.phoneBodies.map((e) => e.$1), contains('/api/phone/handover'));
      expect(await rig.kv.get(PhoneMode.pendingKey), isNull);
      await send(rig, RequestBody.message(phoneSid, 'on'));
      final resume = rig.pcRequests.single;
      expect(resume['kind'], 'session_resume');
      final rid = rig.queue.keys.single;
      rig.pcEnds(rid);
      await pause(50);
      expect(rig.pcRequests.map((r) => r['kind']), [
        'session_resume',
        'message',
      ]);
      expect(rig.sessions.onPhone(phoneSid), isFalse);
    },
  );

  test('a refused handover (409) is tried again', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..handoverStatus = 409;
    await send(rig, RequestBody.sessionStart(subject: 'maths'));
    await rig.pcBeats();
    expect(rig.mode.side.value, PhoneSide.phone);
    rig.handoverStatus = 200;
    await pause(60);
    expect(rig.mode.side.value, PhoneSide.pc);
  });

  test('unsent work: flushed once the PC has it', () async {
    final rig = Rig()..pending = 2;
    await rig.kv.set(PhoneMode.pendingKey, '1');
    await rig.mode.flushUnsent();
    expect(await rig.kv.get(PhoneMode.pendingKey), '1');
    rig.pending = 0;
    await rig.mode.flushUnsent();
    expect(await rig.kv.get(PhoneMode.pendingKey), isNull);
  });

  test('unsent work: a server from before is started anew', () async {
    final rig = Rig();
    await rig.kv.set(PhoneMode.pendingKey, '1');
    await rig.mode.start();
    rig.statusFailsOnce = 401;
    await rig.mode.flushUnsent();
    expect(await rig.kv.get(PhoneMode.pendingKey), isNull);
    expect(
      rig.phoneBodies.where((e) => e.$1 == '/api/phone/login'),
      hasLength(2),
    );
  });

  test('nothing unsent: the server is not started', () async {
    final rig = Rig();
    await rig.mode.flushUnsent();
    expect(rig.phoneCalls, isEmpty);
  });
}
