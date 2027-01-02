import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/relay/inbox.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/local_page.dart';
import 'package:tutor_server/src/relay/worker_beat.dart';
import 'package:tutor_server/src/store.dart';

import 'relay_rig.dart';

/// The page on a real port, and the kinds that were served.
class _Page {
  new(this.rig, this.tree, this.page, this.http, this.served);

  static Future<_Page> open({
    Duration keepAlive = const Duration(hours: 1),
  }) async {
    final rig = await RelayRig.open(isLocalFirst: true);
    final served = <String>[];
    final server = rig.serverWith({
      'card_done': (context) async {
        served.add(context.request.rid);
        return {};
      },
    });
    final tree = rig.tree as LocalFirst;
    final page = LocalPage(
      rig.parts,
      tree,
      inbox: Inbox(rig.parts, server),
      server: server,
      beat: WorkerBeat(rig.parts, server),
      keepAlive: keepAlive,
    );
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) => unawaited(page.take(request)));
    return _Page(rig, tree, page, http, served);
  }

  final RelayRig rig;
  final LocalFirst tree;
  final LocalPage page;
  final HttpServer http;
  final List<String> served;
  final HttpClient client = HttpClient();

  Uri url(String path) => Uri.parse('http://127.0.0.1:${http.port}$path');

  /// The first [count] frames of a listen.
  Future<List<String>> frames(
    String node,
    int count, [
    String query = '',
  ]) async {
    final request = await client.getUrl(
      url('/api/mirror/$treeRoot/$node.json$query'),
    );
    final reply = await request.close();
    expect(reply.headers.value('cache-control'), 'no-store');
    final text = StringBuffer();
    await for (final chunk in reply.transform(utf8.decoder)) {
      text.write(chunk);
      if ('\n\n'.allMatches('$text').length >= count) break;
    }
    return '$text'.split('\n\n').take(count).toList();
  }

  Future<void> sendWell(String id, Json body) async {
    final (status, answer) = await send(id, jsonEncode(body));
    expect(status, 202);
    expect(answer, {'rid': id});
  }

  Future<(int, Object?)> send(String id, String body) async {
    final request = await client.postUrl(url('/api/relay/$id'));
    request.write(body);
    final reply = await request.close();
    return (
      reply.statusCode,
      jsonDecode(await utf8.decodeStream(reply)) as Object?,
    );
  }
}

Json _map(Object? value) => value is Json ? value : fail('no map: $value');

Json _data(String frame) => _map(jsonDecode(frame.split('data: ').last));

void main() {
  test('which nodes are mirrored', () {
    expect(mirroredNode('$treeRoot/live.json'), 'live');
    expect(
      mirroredNode('$treeRoot/sessions/20261213-114150-5d95.json'),
      'sessions/20261213-114150-5d95',
    );
    for (final no in [
      '$treeRoot/sessions/x.json',
      '$treeRoot/subjects.json',
      'other/live.json',
    ]) {
      expect(mirroredNode(no), isNull);
    }
  });

  test('a listen is seeded from the files and then goes on', () async {
    final at = await _Page.open();
    await at.rig.engine.start();
    final id = at.rig.parts.liveId;
    final session = at.frames('sessions/$id', 2);
    await at.rig.until(() async => at.tree.mirror.listeners == 1);
    await at.tree.put('sessions/$id/meta/busy', {'phase': 'thinking'});
    final [first, second] = await session;
    expect(first, startsWith('event: put\n'));
    expect(_map(_data(first)['data'])['msgs'], isNotEmpty);
    expect(_data(second), {
      'path': '/meta/busy',
      'data': {'phase': 'thinking'},
    });
    final [live] = await at.frames('live', 1);
    expect(_map(_data(live)['data'])['session'], id);
    final [workers] = await at.frames('presence/workers', 1);
    expect(_map(_map(_data(workers)['data'])[rigWorker])['beat'], at.rig.ms);
  });

  test(
    'requests are ranged, a quiet listen lives, a closed one ends',
    () async {
      final at = await _Page.open(keepAlive: const Duration(milliseconds: 20));
      at.tree.mirror
        ..put('requests/${requestId(0)}', {'x': 0})
        ..put('requests/${requestId(2)}', {'x': 2});
      final from = Uri.encodeQueryComponent('"${requestId(1)}"');
      final [first, second] = await at.frames(
        'requests',
        2,
        '?orderBy=%22%24key%22&startAt=$from',
      );
      expect(_data(first)['data'], {
        requestId(2): {'x': 2},
      });
      expect(second, 'event: keep-alive\ndata: null');
      await at.rig.until(() async => at.tree.mirror.listeners == 0);
    },
  );

  test('other nodes are not served', () async {
    final at = await _Page.open();
    final request = await at.client.getUrl(
      at.url('/api/mirror/$treeRoot/subjects.json'),
    );
    expect((await request.close()).statusCode, 404);
  });

  test('a Send is written and served, also without a database', () async {
    final at = await _Page.open();
    final id = requestId(3);
    final body = at.rig.request('card_done', {'card': 'a', 'done': true});
    await at.sendWell(id, body);
    await at.rig.until(() async => at.served.contains(id));
    expect(await at.rig.at('requests/$id/req/kind'), 'card_done');

    final away = requestId(4);
    at.rig.live.broken.addAll([
      for (final what in ['req', 'claim', 'result'])
        'PUT $treeRoot/requests/$away/$what',
    ]);
    await at.sendWell(away, body);
    await at.rig.until(() async => at.served.contains(away));
    await at.rig.until(
      () async => at.tree.mirror.at('requests/$away/result') != null,
    );
    at.rig.live.broken.clear();
  });

  test('a wrong Send is refused', () async {
    final at = await _Page.open();
    expect((await at.send('x', '{}')).$1, 400);
    expect((await at.send(requestId(5), '{bad')).$1, 400);
    expect((await at.send(requestId(5), '[]')).$1, 400);
    expect(at.served, isEmpty);
  });
}
