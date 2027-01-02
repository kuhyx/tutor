/// The server starts, answers, and stops; the relay serves each request.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' show SetupError;
import 'package:test/test.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/program/relay_host.dart';
import 'package:tutor_server/src/program/serve.dart';
import 'package:tutor_server/src/relay/connection.dart';
import 'package:tutor_server/src/relay/local_first.dart';
import 'package:tutor_server/src/relay/phased_session.dart';
import 'package:tutor_server/src/relay/request.dart';

import 'lesson_fakes.dart';
import 'random_lesson.dart';
import 'relay_rig.dart';
import 'subjects.dart';

/// The parts of a home with random data; [warned] gets its log.
TutorParts _partsOf(List<String> warned) {
  final home = Directory.systemTemp.createTempSync('tutor_serve');
  addTearDown(() => home.deleteSync(recursive: true));
  final root = Directory('${home.path}/data')..createSync();
  inventSubjects(root);
  addFresh(root);
  final web = Directory('${home.path}/web')..createSync();
  File('${web.path}/index.html').writeAsStringSync('the page');
  return TutorParts(
    environment: {
      'HOME': home.path,
      'TUTOR_DATA': root.path,
      'TUTOR_KEY': (File('${home.path}/key')..writeAsStringSync('secret')).path,
      'TUTOR_THEORY_PHASE': writePhase(File('${home.path}/phase')).path,
      'TUTOR_WEBAPP_DIR': web.path,
      'LEETCODE_GUARD_DATA': '${home.path}/guard',
    },
    repo: Directory('../..'),
    warn: warned.add,
  );
}

Future<(int, String)> _get(int port, String path) async {
  final client = HttpClient();
  final request = await client.getUrl(Uri.parse('http://127.0.0.1:$port$path'));
  final reply = await request.close();
  final text = await utf8.decodeStream(reply);
  client.close();
  return (reply.statusCode, text);
}

void main() {
  test('each kind of request has a handler', () async {
    final rig = await RelayRig.open(isLocalFirst: true);
    final parts = _partsOf([]);
    final host = RelayHost(
      parts,
      parts.engineWith((_) => throw StateError('no model in this test')),
      rig.tree as LocalFirst,
      serving: Serving(),
      name: rigWorker,
    );
    expect(host.handlers.keys.toSet(), requestKinds.keys.toSet());
  });

  test('it serves the page and its state, and then lets go', () async {
    final warned = <String>[];
    final run = TutorRun(_partsOf(warned), (
      port: 0,
      isFresh: false,
      hasRelay: false,
    ));
    await run.start();
    final port = run.port;
    expect(await _get(port, '/app/'), (200, 'the page'));
    final (code, text) = await _get(port, '/api/state');
    expect(code, 200);
    expect(jsonDecode(text), containsPair('session_id', ''));
    expect(await isPortBusy(port), isTrue);
    await run.stop();
    expect(await isPortBusy(port), isFalse);
    expect(warned.last, 'tutor: http://127.0.0.1:$port/app/');
  });

  test('a home that was never signed in reaches no database', () async {
    final environment = _partsOf([]).environment;
    await expectLater(
      connectTree(environment: environment),
      throwsA(isA<SetupError>()),
    );
    final config = Directory('${environment['HOME']}/.config/crdt-sync')
      ..createSync(recursive: true);
    // A closed port of this PC: even a mistake stays here.
    File('${config.path}/firebase.json').writeAsStringSync(
      jsonEncode({
        'apiKey': 'k',
        'databaseURL': 'http://127.0.0.1:9',
        'email': 'a@b.c',
      }),
    );
    await expectLater(
      connectTree(environment: environment),
      throwsA(isA<SetupError>()),
    );
    expect(relayPassphrase((_, _) {}, environment: environment), isEmpty);
  });

  test('a port that is in use ends it', () async {
    final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(other.close);
    final warned = <String>[];
    final code = await serveTutor(_partsOf(warned), (
      port: other.port,
      isFresh: false,
      hasRelay: false,
    ));
    expect(code, 1);
    expect(warned.single, contains('already in use'));
  });
}
