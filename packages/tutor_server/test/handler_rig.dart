/// The same requests to the handlers of Dart and of Python.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'relay_rig.dart';
import 'sync_rig.dart';
import 'twin.dart';

class _NoClaim implements Claim {
  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// One request at a time, and what the app uploaded before it.
typedef HandlerStep = ({
  double now,
  String kind,
  Json body,
  List<List<Object?>> writes,
});

/// Plays steps to the handlers of both sides.
class HandlerTwin {
  /// On the data of [rig]. Python reads its fakes from the module [fakes].
  new(this.rig, {this.env = const {}, this.fakes = '', this.more = const {}});

  /// The Dart side.
  final RelayRig rig;

  /// What Python has in its environment; `~~` is the home of its copy.
  final Map<String, String> env;

  /// The Python module whose `begin(engine, case)` puts the fakes in place.
  final String fakes;

  /// More fields of the job for [fakes].
  final Json more;

  Future<Object?> _answer(
    Map<String, RequestHandler> handlers,
    String id,
    Object? stored,
  ) async {
    try {
      final request = Request.of(id, stored);
      return await handlers[request.kind]!(
        RequestContext(request, rig.parts, _NoClaim()),
      );
    } on RequestError catch (error) {
      return ['refused', error.code.word, error.message, error.extra];
    } on ClaudeUnavailable catch (error) {
      return ['outage', error.reason];
    }
  }

  /// Checks that [handlers] answer [steps] as Python does and leave the same
  /// files and nodes at [left]; gives the answers of Dart at once, while Python
  /// still runs beside the test.
  Future<List<Object?>> check(
    Map<String, RequestHandler> handlers,
    List<HandlerStep> steps, {
    List<String> left = const [],
    String Function(String said)? soften,
  }) async {
    final theirs = Directory.systemTemp.createTempSync('tutor_handlers');
    addTearDown(() => theirs.deleteSync(recursive: true));
    changeFiles(theirs, filesIn(rig.home));
    final live = await LiveRtdb.start();
    addTearDown(live.close);
    final job = [
      for (final (at, step) in steps.indexed)
        {
          'now': step.now,
          'rid': requestId(at),
          'writes': step.writes,
          'request': {
            'kind': step.kind,
            'dev': rigPhone,
            'created': (step.now * 1000).round(),
            'body': step.body,
          },
        },
    ];
    final said = <Object?>[];
    for (final step in job) {
      rig.lesson.now = step['now']! as double;
      for (final [path, value]
          in (step['writes']! as List<Object?>).cast<List<Object?>>()) {
        await rig.tree.put(path! as String, value);
      }
      said.add(
        await _answer(handlers, step['rid']! as String, step['request']),
      );
    }
    said.add([for (final path in left) await rig.at(path)]);
    final asked = {
      'key': '${theirs.path}/key',
      'phase': '${theirs.path}/phase',
      'pages': <String, String>{},
      'env': {
        for (final MapEntry(:key, :value) in env.entries)
          key: value.replaceAll('~~', theirs.path),
      },
      'fakes': fakes,
      'lessons': [
        {
          'root': '${theirs.path}/data',
          'url': live.url,
          'steps': job,
          'left': left,
          ...more,
        },
      ],
    };
    Object? plain(Object? said, String home) {
      final text = jsonEncode(said).replaceAll(home, '');
      return jsonDecode(soften == null ? text : soften(text));
    }

    Object? files(Directory home) => plain({
      for (final MapEntry(:key, :value) in filesIn(home).entries)
        if (!key.endsWith('.lock') && key != 'done.jsonl') key: value,
    }, home.path);
    final mine = plain(said, rig.home.path)! as List<Object?>;
    final mineLeft = files(rig.home);
    await beside(() async {
      final answer = await askPython('handler_twin.py', asked);
      final [python] = answer! as List<Object?>;
      final others = plain(python, theirs.path)! as List<Object?>;
      for (final (at, step) in steps.indexed) {
        expect(
          differenceOf(mine[at], others[at]),
          isNull,
          reason: 'step $at: ${step.kind} ${jsonEncode(step.body)}',
        );
      }
      expect(differenceOf(mine.last, others.last), isNull, reason: 'the nodes');
      expect(differenceOf(mineLeft, files(theirs)), isNull);
    });
    return said;
  }
}
