import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/feedback_log.dart';
import 'package:tutor_server/src/relay/feedback_drain.dart';
import 'package:tutor_server/src/store.dart';

import 'difference.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';
import 'twin.dart';

final _ids = UlidGenerator(random: chance);

/// An upload that is mostly right, and how the report names it.
(Json, List<Object?>) _file() {
  final bytes = Uint8List.fromList([
    for (var left = 1 + chance.nextInt(40); left > 0; left--)
      chance.nextInt(256),
  ]);
  final text = base64Encode(bytes);
  final half = text.length ~/ 2;
  final id = _ids.next(at: firstTime);
  return (
    {
      'upload': rarely() ? 'no id' : id,
      'chunks': one([2, 2, 2, 2, 3, 0, 99]),
      'sha256': rarely() ? 'other' : '${sha256.convert(bytes)}',
      'name': one(['a b.png', '../ż.pdf', '', '...', null, 'n' * 99]),
    },
    [
      'uploads/$id',
      {
        'c0001': rarely() ? '*' : text.substring(0, half),
        'c0002': text.substring(half),
      },
    ],
  );
}

/// A worker where nothing is due, so that a lesson can start.
Future<RelayRig> _open() async {
  final rig = await RelayRig.open();
  writeText(File('${rig.lesson.root.path}/log.jsonl'), '');
  return rig;
}

void main() {
  test('the reports become those of Python', () async {
    final rig = await _open();
    await rig.engine.start(subject: 'fresh');
    final session = rig.engine.live!.talk.sessionId;
    rig.lesson.restart(); // both read the transcript
    final writes = <List<Object?>>[
      ['feedback/junk', 'x'],
      for (var left = 60; left > 0; left--)
        ...() {
          final files = [
            for (var some = chance.nextInt(3); some > 0; some--) _file(),
          ];
          return [
            for (final (_, upload) in files) upload,
            [
              'feedback/${_ids.next(at: firstTime)}',
              if (rarely(20))
                'no object'
              else
                {
                  'text': one(['  wrong ż ', 'x' * 4001, '', 'ok', 7]),
                  if (rarely(3)) 'category': one(['ui', 'nope']),
                  'session': one([session, session, 'x', null]),
                  'msg': one(['m0001', 'm0002', 'm0999', 'm1', null]),
                  'route': one(['/a', 'r' * 600, null]),
                  'dev': one([rigPhone, null]),
                  if (files.isNotEmpty)
                    'files': [for (final (file, _) in files) file],
                },
            ],
          ];
        }(),
    ];
    final theirs = Directory.systemTemp.createTempSync('tutor_feedback');
    addTearDown(() => theirs.deleteSync(recursive: true));
    changeFiles(theirs, filesIn(rig.home));
    final live = await LiveRtdb.start();
    addTearDown(live.close);
    for (final [path, value] in writes) {
      await rig.tree.put(path! as String, value);
    }
    final reports = FeedbackLog(rig.lesson.root, now: DateTime.now);
    final drain = FeedbackDrain(rig.parts, reports);
    final moved = [await drain.run(), await drain.run()];
    final mine = [
      moved,
      [reports.resolve(1), reports.resolve(999)],
      [await rig.at('feedback'), await rig.at('uploads')],
      reports.read(),
    ];
    final answer = await askPython('feedback_twin.py', {
      'key': '${theirs.path}/key',
      'phase': '${theirs.path}/phase',
      'pages': <String, String>{},
      'lessons': [
        {'root': '${theirs.path}/data', 'url': live.url, 'writes': writes},
      ],
    });
    Object? plain(Object? said, String home) => jsonDecode(
      jsonEncode(said)
          .replaceAll(home, '')
          .replaceAll(RegExp(r'"\d{4}-\d\d-\d\dT[^"]*\+00:00"'), '"now"'),
    );
    final [python] = answer! as List<Object?>;
    expect(
      differenceOf(plain(mine, rig.home.path), plain(python, theirs.path)),
      isNull,
    );
    Map<String, List<int>> saved(Directory home) => {
      for (final file in Directory(
        '${home.path}/data/feedback_files',
      ).listSync(recursive: true).whereType<File>())
        file.path.substring(home.path.length): file.readAsBytesSync(),
    };
    expect(saved(rig.home), saved(theirs));
    expect(saved(rig.home), isNotEmpty);
    expect(reports.read().map((one) => one['snapshot']), contains(isNotNull));
  });

  test('a report on the lesson that runs has its message', () async {
    final rig = await _open();
    await rig.engine.start(subject: 'fresh');
    final session = rig.engine.live!.talk.sessionId;
    await rig.tree.put('feedback/${_ids.next(at: firstTime)}', {
      'text': 'wrong',
      'session': session,
      'msg': 'm0001',
    });
    final reports = FeedbackLog(rig.lesson.root, now: DateTime.now);
    expect(await FeedbackDrain(rig.parts, reports).run(), 1);
    final report = reports.read().single;
    expect(report['session_id'], session);
    expect(report['card_id'], rig.engine.live!.talk.cards.first);
    expect(report['snapshot'], isNotNull);
  });
}
