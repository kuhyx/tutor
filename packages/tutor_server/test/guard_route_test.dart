import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/guard_route.dart';
import 'package:tutor_server/src/store.dart';

const Json _theory = {'checked': true, 'unit': 'm0'};

void main() {
  late HttpServer server;
  late Future<void> Function(HttpResponse) answer;
  late GuardRoute route;
  final warned = <String>[];
  var asked = 0;
  var now = Duration.zero;

  Future<void> say(HttpResponse to, Object? body) async =>
      to.write(body is String ? body : jsonEncode(body));

  setUp(() async {
    warned.clear();
    asked = 0;
    now = const Duration(hours: 1);
    answer = (to) => say(to, {'theory': _theory});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      asked++;
      await answer(request.response);
      await request.response.close();
    });
    route = GuardRoute(
      'http://127.0.0.1:${server.port}/api/theory',
      warn: warned.add,
      elapsed: () => now,
    );
  });

  test('an answer is kept for 5 s, and a failure for 30 s', () async {
    expect(await route.theory(), _theory);
    now += const Duration(seconds: 4);
    answer = (to) async => to.statusCode = 500;
    expect(await route.theory(), _theory);
    expect(asked, 1);
    now += const Duration(seconds: 1);
    expect(await route.theory(), isNull);
    answer = (to) => say(to, {'theory': _theory});
    now += const Duration(seconds: 29);
    expect(await route.theory(), isNull);
    expect(asked, 2);
    now += const Duration(seconds: 1);
    expect(await route.theory(), _theory);
    expect(warned, [contains('HTTP 500'), contains('reachable again')]);
  });

  test('two at once ask once', () async {
    expect(await Future.wait([route.theory(), route.theory()]), [
      _theory,
      _theory,
    ]);
    expect(asked, 1);
  });

  test('a slow guard costs half a second, once', () async {
    final isOver = Completer<void>();
    addTearDown(isOver.complete);
    answer = (to) async {
      to.write('{"theory"');
      await to.flush();
      await isOver.future;
    };
    final watch = Stopwatch()..start();
    expect(await route.theory(), isNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(await route.theory(), isNull);
    expect(asked, 1);
  });

  for (final (name, body) in <(String, Object?)>[
    ('nested', '${'[' * 2000}${']' * 2000}'),
    ('a long page', '<html>${'x' * 5000}'),
    ('a page', '<html>no route</html>'),
    (
      'a good map that is too long',
      {
        'theory': {'unit': 'u' * 5000},
      },
    ),
    ('a list', [_theory]),
    ('no map', {'theory': 3}),
  ]) {
    test('$name is no answer', () async {
      answer = (to) => say(to, body);
      expect(await route.theory(), isNull);
      expect(await route.theory(), isNull);
      expect(warned, hasLength(1));
    });
  }

  test('only http, and a guard that is away is no error', () async {
    for (final url in ['file:///etc/passwd', 'junk', 'http://127.0.0.1:1/']) {
      final other = GuardRoute(url, warn: warned.add);
      expect(await other.theory(), isNull, reason: url);
    }
    expect(warned, hasLength(3));
  });
}
