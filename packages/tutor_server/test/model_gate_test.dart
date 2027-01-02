import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

import 'chat_rig.dart';
import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'relay_rig.dart';
import 'subjects.dart';

Future<(ChatRig, HttpServer)> _open() async {
  final home = Directory.systemTemp.createTempSync('tutor_gate');
  addTearDown(() => home.deleteSync(recursive: true));
  final root = Directory('${home.path}/data')..createSync();
  inventSubjects(root);
  addFresh(root);
  File('${root.path}/.config/omniroute/api_key')
    ..createSync(recursive: true)
    ..writeAsStringSync('the key\n');
  final gateway = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => gateway.close(force: true));
  gateway.listen((request) {
    final isMine =
        request.uri.path == '/v1/models' &&
        request.headers.value('authorization') == 'Bearer the key';
    request.response.statusCode = isMine ? 200 : 401;
    unawaited(request.response.close());
  });
  final lesson = RandomLesson(
    root,
    File('${home.path}/key')..writeAsStringSync('secret'),
    writePhase(File('${home.path}/phase')),
    isFree: false,
  );
  return (
    ChatRig(
      lesson,
      environment: {'TUTOR_FREE_GATEWAY': 'http://127.0.0.1:${gateway.port}'},
    ),
    gateway,
  );
}

Json _node(String kind, [Json body = const {}]) => {
  'kind': kind,
  'dev': rigPhone,
  'created': 1791000000000,
  'body': body,
};

Matcher _refused(RequestCode code) =>
    throwsA(isA<RequestError>().having((one) => one.code, 'code', code));

void main() {
  test('a free session stays on the free model until the next start', () async {
    final (rig, _) = await _open();
    final seen = <(String, bool)>[];
    Future<void> ask(String kind, [Json body = const {}]) => rig.probe(
      _node(kind, body),
      (gate, context) => gate.asks((context) async {
        seen.add((kind, isFreeBackend));
        if (kind == 'session_start') await rig.lesson.engine.start();
        return {};
      })(context),
    );
    await ask('session_start', {'free': true});
    final session = rig.lesson.engine.live!.talk.sessionId;
    await ask('message', {'session': session, 'text': 'hi'});
    await rig.probe(
      _node('card_done', {'card': 'c0-1', 'done': true}),
      (gate, context) => gate.marks((_) async {
        seen.add(('card_done', isFreeBackend));
        return {};
      })(context),
    );
    await ask('session_start');
    await ask('message', {'session': session, 'text': 'hi'});
    expect(seen, [
      ('session_start', true),
      ('message', true),
      ('card_done', true),
      ('session_start', false),
      ('message', false),
    ]);
  });

  test('a free start is refused without its gateway', () async {
    final (rig, gateway) = await _open();
    await gateway.close(force: true);
    await expectLater(
      rig.serve(_node('session_start', {'free': true})),
      _refused(.freeUnavailable),
    );
    expect(rig.lesson.engine.live, isNull);
  });

  test('an outage in a free session is one of the gateway', () async {
    final (rig, _) = await _open();
    await expectLater(
      rig.probe(
        _node('session_start', {'free': true}),
        (gate, context) => gate.asks(
          (_) async => throw const ClaudeUnavailable('network'),
        )(context),
      ),
      _refused(.freeUnavailable),
    );
  });

  test('while Claude is out and no local model is there, a request that needs '
      'one is refused before it starts', () async {
    final (rig, _) = await _open();
    OutageLog(
      rig.lesson.root,
      warn: printOnFailure,
    ).record('network', rig.lesson.now);
    await expectLater(
      rig.serve(_node('session_start')),
      throwsA(isA<ClaudeUnavailable>()),
    );
    expect(rig.lesson.engine.live, isNull);
  });
}
