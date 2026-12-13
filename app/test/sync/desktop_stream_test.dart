import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/sync/desktop_stream.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/sync/rtdb_stream.dart';

const _sid = '20261213-114150-5d95';
const _rid = '01J0000000000000000000000R';
final Uri _page = Uri.parse('http://127.0.0.1:8765/');

/// A desktop stream whose server answers [local] for its own listens.
({DesktopStream stream, List<Uri> asked}) _desktop({int local = 200}) {
  final asked = <Uri>[];
  final web = MockClient.streaming((req, _) async {
    asked.add(req.url);
    final status = req.url.host == '127.0.0.1' ? local : 200;
    final body = status == 200
        ? 'event: put\ndata: {"path":"/","data":{"session":"$_sid"}}\n\n'
        : 'not mirrored';
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)).asBroadcastStream(),
      status,
    );
  });
  final client = RtdbClient(
    databaseUrl: 'https://db',
    idToken: () async => 'tok',
    httpClient: web,
    namespace: '',
  );
  Future<void> never(Duration _) => Completer<void>().future;
  final stream = DesktopStream(
    client,
    RtdbStream(LocalMirrorClient(_page, client), sleep: never),
    sleep: never,
  );
  return (stream: stream, asked: asked);
}

Future<List<RtdbEvent>> _take(Stream<RtdbEvent> events) async {
  final got = <RtdbEvent>[];
  final sub = events.listen(got.add);
  await pumpEventQueue();
  await sub.cancel();
  return got;
}

void main() {
  test(
    'the PC-written listens go to the page server, the rest to Firebase',
    () async {
      final d = _desktop();
      final live = await _take(d.stream.listen(Paths.live));
      await _take(d.stream.listen(Paths.session(_sid)));
      await _take(d.stream.listen(Paths.workers));
      await _take(d.stream.listen(Paths.requests, query: keyRangeQuery(_rid)));
      await _take(d.stream.listen(Paths.rev));
      expect(live.whereType<RtdbPut>().single.data, {'session': _sid});
      expect(d.asked.map((u) => u.path), [
        '/api/mirror/${Paths.live}.json',
        '/api/mirror/${Paths.session(_sid)}.json',
        '/api/mirror/${Paths.workers}.json',
        '/api/mirror/${Paths.requests}.json',
        '/${Paths.rev}.json',
      ]);
      expect(d.asked[3].queryParameters['startAt'], '"$_rid"');
      expect(d.asked[4].host, 'db');
      expect(DesktopStream.isLocal(Paths.subjects), isFalse);
    },
  );

  test(
    'a server with no local listens: Firebase, now and from then on',
    () async {
      final d = _desktop(local: 404);
      final live = await _take(d.stream.listen(Paths.live));
      await _take(d.stream.listen(Paths.session(_sid)));
      expect(live.whereType<RtdbPut>().single.data, {'session': _sid});
      // The 404 never reaches the listener; only the fake's end does.
      expect(live.whereType<RtdbDisconnected>().map((e) => e.error), [null]);
      expect(d.asked.map((u) => u.host), ['127.0.0.1', 'db', 'db']);
    },
  );
}
