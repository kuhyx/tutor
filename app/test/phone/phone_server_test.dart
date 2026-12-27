import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tutor/phone/phone_server.dart';

import 'phone_rig.dart';

void main() {
  test('every request to the phone carries the bearer', () async {
    final rig = Rig();
    final server = (await rig.mode.start())!;
    await server.status();
    expect(rig.phoneCalls, isNotEmpty);
    for (final call in rig.phoneCalls) {
      expect(call.url.host, '127.0.0.1');
      expect(call.headers['authorization'], 'Bearer fake-token');
    }
  });

  test('no other address gets the bearer', () async {
    var sent = 0;
    final client = BearerClient(
      MockClient((_) async {
        sent++;
        return http.Response('', 200);
      }),
      Uri.parse('http://127.0.0.1:8778'),
      'fake-token',
    );
    await expectLater(
      client.get(Uri.parse('https://db/x.json')),
      throwsA(isA<http.ClientException>()),
    );
    expect(sent, 0);
  });

  test('a failed call and a login tell no secret', () async {
    final rig = Rig();
    final server = (await rig.mode.start())!;
    rig.handoverStatus = 500;
    final error = await server.handover().then<Object>(
      (_) => 'none',
      onError: (Object e) => e,
    );
    expect('$error', 'PhoneServerException(/api/phone/handover, 500)');
    expect('${await rig.mode.login()}', isNot(contains(idToken)));
  });

  test('the phone client writes nothing to the database', () async {
    final rig = Rig();
    final server = (await rig.mode.start())!;
    final client = server.relay.client;
    await expectLater(client.put('a', 1), throwsA(isA<PhoneServerException>()));
    await expectLater(
      client.patch('a', {'b': 1}),
      throwsA(isA<PhoneServerException>()),
    );
    await expectLater(client.delete('a'), throwsA(isA<PhoneServerException>()));
    expect(rig.pcCalls, isEmpty);
  });
}
