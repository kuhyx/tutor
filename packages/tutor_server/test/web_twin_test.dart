/// The server on 127.0.0.1 answers each request as the one of Python.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/signed_state.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/web/local_server.dart';
import 'package:tutor_server/src/web/web_app.dart';

import 'difference.dart';
import 'lesson_fakes.dart';
import 'lesson_replies.dart';
import 'quiz_files.dart';
import 'random_lesson.dart';
import 'subjects.dart';
import 'twin.dart';

const _kept = ['content-type', 'location', 'cache-control'];
const _picture = '0123456789abcdef';
const _session = {
  'id_token': 'a.b.c',
  'refresh_token': 'r',
  'expires_at': '2099-01-01T00:00:00Z',
};

/// A server on a free port and what it was asked.
class _Site {
  new(this.server, this.lesson);

  final LocalServer server;
  final RandomLesson lesson;
  final HttpClient client = HttpClient();
  final asked = <Json>[];

  /// What is written before the next request.
  Map<String, String> files = {};
  String _tag = '';

  /// The status, the headers and the body of the answer, as the twin has them.
  Future<List<Object?>> ask(
    String method,
    String path, {
    String body = '',
    Map<String, String> headers = const {},
  }) async {
    final said = {
      'host': '127.0.0.1:${server.port}',
      if (method == 'POST') 'content-type': 'application/json',
      ...headers,
    };
    asked.add({
      'files': files,
      'at': lesson.now,
      'method': method,
      'path': path,
      'headers': said,
      'body': body,
    });
    files = {};
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    request.followRedirects = false;
    said.forEach(
      (name, value) => request.headers.set(name, value == 'TAG' ? _tag : value),
    );
    request.add(utf8.encode(body));
    final reply = await request.close();
    final text = await utf8.decodeStream(reply);
    _tag = reply.headers.value('etag') ?? _tag;
    return [
      reply.statusCode,
      {
        for (final name in _kept)
          name: _isRefused(reply.statusCode) ? null : reply.headers.value(name),
      },
      _bodyOf(reply, text),
    ];
  }

  /// Their text is of no use to anyone.
  static bool _isRefused(int status) => const {404, 405}.contains(status);

  static Object? _bodyOf(HttpClientResponse reply, String text) {
    if (reply.headers.value('content-type') != 'application/json') {
      return _isRefused(reply.statusCode) ? null : text;
    }
    final body = jsonDecode(text);
    if (body is Json && body.containsKey('traceback')) {
      body
        ..remove('traceback')
        ..remove('type');
    }
    return body;
  }
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('tutor_web'));
  tearDown(() => home.deleteSync(recursive: true));

  void write(String name, String text) => File('${home.path}/$name')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  Future<_Site> open() async {
    final root = Directory('${home.path}/d/data')..createSync(recursive: true);
    final python = Directory('${home.path}/p/data')
      ..createSync(recursive: true);
    inventSubjects(python);
    addFresh(python);
    write('key', 'secret');
    final phase = writePhase(File('${home.path}/phase'));
    final key = File('${home.path}/key');
    File('${python.path}/ledger.json').writeAsStringSync(
      jsonEncode({
        'entries': [
          for (final day in ['2026-10-01', '2026-10-02'])
            _sign({'kind': 'tutor_minutes', 'entry_id': day, 'day': day}),
        ],
      }),
    );
    copySubjects(python, root);
    File('${python.path}/ledger.json').copySync('${root.path}/ledger.json');
    final lesson = RandomLesson(root, key, phase, isFree: false);
    final server = LocalServer(
      engine: lesson.engine,
      web: WebApp(
        folder: Directory('${home.path}/web'),
        session: File('${home.path}/auth.json'),
        passphrase: File('${home.path}/password'),
        warn: printOnFailure,
      ),
      images: Directory('${home.path}/media'),
      diagrams: Directory('${home.path}/media'),
      signed: SignedState(
        LedgerPaths(folder: root, keyFile: key),
        warn: printOnFailure,
      ),
      warn: printOnFailure,
    );
    await server.start(port: 0);
    final site = _Site(server, lesson);
    addTearDown(() async {
      site.client.close(force: true);
      await server.stop();
    });
    return site;
  }

  test('the answers are those of Python', () async {
    write('web/index.html', '<html>żółw</html>');
    write('web/main.dart.wasm', 'asm');
    write('web/main.dart.js', 'let a');
    write('web/assets/a b.json', '{"a": 1}');
    write('media/$_picture.png', 'png');
    write('media/$_picture-2.svg', '<svg/>');
    write('media/secret.txt', 'no');
    final site = await open();
    final mine = <List<Object?>>[];
    Future<void> ask(
      String method,
      String path, {
      String body = '',
      Map<String, String> headers = const {},
    }) async =>
        mine.add(await site.ask(method, path, body: body, headers: headers));
    Future<void> post(String path, Object? body) =>
        ask('POST', path, body: jsonEncode(body));
    await onBackend(() async {
      for (final path in [
        '/', '/app', '/app/', '/app/main.dart.wasm', '/app/main.dart.js', //
        '/app/assets/a%20b.json', '/app/none.js', '/app/%2e%2e/auth.json',
        '/app/..%2fauth.json', '/app/a%00b', '/static/app.js', '/none',
        '/media/$_picture.png', '/media/$_picture-2.svg', '/media/secret.txt',
        '/media/$_picture.jpg', '/media/..%2fkey', '/api/state', '/api/start',
        '/app/sync-credentials', '/app/sync-passphrase', //
      ]) {
        await ask('GET', path);
      }
      await ask('HEAD', '/app/');
      final secrets = {
        'auth.json': jsonEncode({..._session, 'extra': 1}),
        'password': ' hunter2\n',
      };
      for (final MapEntry(:key, :value) in secrets.entries) {
        write(key, value);
      }
      site.files = {
        for (final MapEntry(:key, :value) in secrets.entries)
          '${home.path}/$key': value,
      };
      for (final path in ['credentials', 'passphrase']) {
        for (final from in ['cross-site', 'none', 'same-origin']) {
          await ask(
            'GET',
            '/app/sync-$path',
            headers: {'sec-fetch-site': from},
          );
        }
      }
      await ask('GET', '/api/state', headers: {'host': 'evil.example'});
      await ask('POST', '/api/stop', headers: {'content-type': 'text/plain'});
      await ask('POST', '/api/stop', headers: {'origin': 'http://evil'});
      for (final since in ['', '?since=2026-10-02']) {
        await ask('GET', '/api/signed-state$since');
        await ask(
          'GET',
          '/api/signed-state$since',
          headers: {'if-none-match': 'TAG'},
        );
      }
      await post('/api/message', {'text': 'hi'});
      await post('/api/message', {'text': '  '});
      await post('/api/message', {'text': 'hi', 'device': 'fridge'});
      await ask('POST', '/api/message', body: 'oops');
      await post('/api/start', {'card_id': 'no-such-card'});
      await post('/api/start', {'device': 'fridge'});
      for (final raw in ['not json {', '[1, 2]', '7', '']) {
        await ask('POST', '/api/start', body: raw);
      }
      for (var at = 0; at < 30; at++) {
        site.lesson.now += 40;
        await post('/api/message', {
          'text': one(['an answer', 'żółw 🐢', 12, ' no idea ']),
          'msg_id': rarely(6) ? 'same' : 'm$at' * 40,
          if (rarely(3)) 'advance_s': one<num>([0, 90, 30.5]),
          if (rarely(3)) 'sent_at': one([site.lesson.now - 5, 'x', null]),
          if (rarely(2)) 'device': one(['phone', 'desktop', null]),
        });
        if (rarely()) await post('/api/start', {'card_id': one(cardIds)});
        if (rarely()) await post('/api/stop', <String, Object?>{});
        if (rarely(4)) await ask('GET', '/api/state');
      }
    }, isFree: site.lesson.isFree);
    for (final name in ['auth.json', 'password']) {
      File('${home.path}/$name').deleteSync();
    }
    final theirs = await askPython('web_twin.py', {
      'key': '${home.path}/key',
      'phase': '${home.path}/phase',
      'pages': lessonPages,
      'port': site.server.port,
      'media': '${home.path}/media',
      'environment': {
        'TUTOR_WEBAPP_DIR': '${home.path}/web',
        'TUTOR_FIREBASE_AUTH': '${home.path}/auth.json',
        'TUTOR_CRDT_PASSWORD': '${home.path}/password',
      },
      'lesson': {
        'root': '${home.path}/p/data',
        'free': false,
        'replies': site.lesson.replies,
      },
      'requests': site.asked,
    });
    final wrong = [
      for (final (at, said) in mine.indexed)
        if (differenceOf(
              jsonDecode(jsonEncode(said)),
              (theirs! as List<Object?>)[at],
            )
            case final found?)
          '${site.asked[at]}:\n$found',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(mine.where((said) => said.first == 200).length, greaterThan(25));
    expect(
      differenceOf(
        quizFiles(site.lesson.root),
        quizFiles(Directory('${home.path}/p/data')),
      ),
      isNull,
    );
  });
}

Json _sign(Json row) => {
  ...row,
  'hmac': rowSignature(row, utf8.encode('secret')),
};
