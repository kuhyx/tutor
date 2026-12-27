// The screen stops listening, the same request is sent again, and new sessions
// asked for twice: no request is ever run on both sides.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/util/load_steps.dart';

import 'phone_rig.dart';

const _offline = "Failed host lookup: 'db'";

void main() {
  RequestBody start() => RequestBody.sessionStart(subject: 'maths');

  test('left while queued: stays on the PC and is followed no more', () async {
    final rig = Rig();
    final sub = rig.relay.send(start()).listen((_) {});
    await pause();
    await sub.cancel();
    await pause();
    expect(rig.relay.inFlight.value, 0);
    await rig.pcGone();
    await pause(50);
    expect(rig.queue, hasLength(1));
    expect(rig.phoneCalls, isEmpty);
  });

  test('left while the phone starts for unsent work: still answered', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..claude.gate = Completer<void>();
    final sub = rig.relay.send(start()).listen((_) {});
    await pause();
    await sub.cancel();
    rig.claude.gate!.complete();
    await pause(50);
    expect(rig.phoneRequests, hasLength(1));
    expect(rig.sessions.onPhone(phoneSid), isTrue);
  });

  test('sent again during the withdraw: never PUT a second time', () async {
    final rig = Rig()..holdDelete = Completer<void>();
    final pending = rig.relay.prepare(start());
    final first = rig.relay.resend(pending).listen((_) {});
    await pause();
    await rig.pcGone();
    await first.cancel();
    final got = <RelayStatus>[];
    rig.relay.resend(pending).listen(got.add);
    await pause();
    rig.holdDelete!.complete();
    await pause(80);
    expect(got.last, isA<RelayDone>());
    expect(rig.queue, isEmpty);
    expect(rig.pcCalls.where((c) => c.startsWith('PUT')), hasLength(1));
    expect(rig.phoneRids.toSet(), {pending.rid});
  });

  test('left during a withdraw that fails: the PC keeps it, no retry', () async {
    final rig = Rig()
      ..holdDelete = Completer<void>()
      ..pcFails = ((method) => method == 'DELETE' ? _offline : null);
    final pending = rig.relay.prepare(start());
    final sub = rig.relay.resend(pending).listen((_) {});
    await pause();
    await rig.pcGone();
    await pause();
    await sub.cancel();
    expect(rig.relay.inFlight.value, 1);
    rig.holdDelete!.complete();
    await pause(50);
    expect(rig.relay.inFlight.value, 0);
    final deletes = rig.pcCalls.where((c) => c.startsWith('DELETE')).length;
    await pause(100);
    expect(
      rig.pcCalls.where((c) => c.startsWith('DELETE')),
      hasLength(deletes),
    );
    expect(rig.phoneRequests, isEmpty);
    expect(rig.queue, contains(pending.rid));
  });

  test('unsure PUT without claude-phone: the request stays queued', () async {
    final rig = Rig()
      ..claude.error = const PhoneClaudeException(
        PhoneClaudeException.notInstalled,
      );
    final pending = rig.relay.prepare(start());
    rig.queue[pending.rid] = {'req': pending.req.toJson()};
    rig.pcFails = (method) => method == 'PUT' ? 'Connection reset' : null;
    final got = await rig.relay.resend(pending).toList();
    expect(got.last, isA<RelayNotSent>());
    expect(rig.queue, contains(pending.rid));
    expect(rig.pcCalls.where((c) => c.startsWith('DELETE')), isEmpty);
  });

  test('a new session with no result is asked for under one rid', () async {
    final rig = Rig()
      ..pcFails = ((_) => _offline)
      ..phoneRefuses = 2;
    rig.sessions.note(pcSid, subject: 'maths', card: 'c1');
    final pending = rig.relay.prepare(RequestBody.message(pcSid, 'hi'));
    final first = await rig.relay.resend(pending).toList();
    expect(first.last, isA<RelayNotSent>());
    final second = await rig.relay.resend(pending).toList();
    expect(second.last, isA<RelayDone>());
    final rids = rig.phoneRids;
    expect(rids.last, pending.rid);
    expect(rids.sublist(0, rids.length - 1).toSet(), hasLength(1));
  });

  test('every waiter for the start is told its step', () async {
    final rig = Rig()..claude.gate = Completer<void>();
    final one = LoadTrack(Steps.start);
    final two = LoadTrack(Steps.start);
    final first = one.run(rig.mode.start);
    await pause();
    final second = two.run(rig.mode.start);
    expect(two.step, LoadStep.phoneStart);
    rig.claude.gate!.complete();
    await Future.wait([first, second]);
    expect(one.step, LoadStep.phoneLogin);
    expect(two.step, LoadStep.phoneLogin);
  });

  test('no claude-phone: no phone step is shown', () async {
    final rig = Rig()
      ..claude.error = const PhoneClaudeException(
        PhoneClaudeException.notInstalled,
      );
    final track = LoadTrack(Steps.start);
    expect(await track.run(rig.mode.start), isNull);
    expect(track.steps, isNot(contains(LoadStep.phoneStart)));
  });
}
