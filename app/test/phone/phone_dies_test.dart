// The server on the phone dies while it serves.
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/request_body.dart';
import 'package:tutor/relay/request_relay.dart';

import 'phone_rig.dart';

const _offline = "Failed host lookup: 'db'";

const _short = Duration(milliseconds: 20);

int _logins(Rig rig) =>
    rig.phoneBodies.where((e) => e.$1 == '/api/phone/login').length;

void main() {
  test('a silent dead server: started anew, the same rid resent', () async {
    final rig = Rig(pulseEvery: _short)
      ..pcFails = ((_) => _offline)
      ..phoneSilent = true;
    final got = <RelayStatus>[];
    final pending = rig.relay.prepare(
      RequestBody.sessionStart(subject: 'maths'),
    );
    rig.relay.resend(pending).listen(got.add);
    // The first test of the file compiles as it runs: no fixed wait.
    while (rig.phoneRids.isEmpty) {
      await pause();
    }
    expect(got.whereType<RelayDone>(), isEmpty);
    rig
      ..phoneSilent = false
      ..claude.backendValue = const PhoneBackend(port: 8779, token: 'new')
      ..statusFailsOnce = 401;
    while (got.lastOrNull is! RelayDone) {
      await pause();
    }
    expect(got.last, isA<RelayDone>());
    expect(got.whereType<RelayNotSent>(), isEmpty);
    expect(rig.phoneRids, [pending.rid, pending.rid]);
    expect(_logins(rig), 2);
    expect(rig.mode.server!.base.port, 8779);
  });

  test('claude-phone is asked again, and a new backend is taken', () async {
    final rig = Rig(pulseEvery: _short, keepEvery: Duration.zero);
    await rig.mode.start();
    await rig.mode.use();
    await pause(50);
    expect(rig.claude.asked, greaterThan(1));
    expect(_logins(rig), 1);
    rig.claude.backendValue = const PhoneBackend(port: 8780, token: 'other');
    await pause(50);
    expect(rig.mode.server!.base.port, 8780);
    expect(_logins(rig), 2);
    // Back on the PC: the pulse stops.
    expect(await rig.mode.release(), isTrue);
    final asked = rig.claude.asked;
    await pause(60);
    expect(rig.claude.asked, asked);
  });

  test('only the server that died is dropped', () async {
    final rig = Rig();
    final old = (await rig.mode.start())!;
    rig.mode.lost(old);
    final next = await rig.mode.start();
    rig.mode.lost(old);
    expect(rig.mode.server, same(next));
  });

  test('a listen keeps its source while there is no server', () async {
    final rig = Rig();
    await rig.mode.start();
    await rig.mode.use();
    final sub = rig.stream.listen(Paths.live).listen((_) {});
    await pause();
    int mirrors() => rig.phoneCalls
        .where((r) => r.url.path.startsWith('/api/mirror/'))
        .length;
    expect(mirrors(), 1);
    rig.mode.lost(rig.mode.server!);
    await pause();
    expect(rig.pcStream.openPaths, isNot(contains(Paths.live)));
    await rig.mode.start();
    await pause();
    expect(mirrors(), 2);
    await sub.cancel();
  });
}
