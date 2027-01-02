import 'dart:convert';
import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/merge_absorb.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

import 'difference.dart';
import 'random_lesson.dart';
import 'relay_rig.dart';
import 'subjects.dart';
import 'sync_rig.dart';
import 'twin.dart';

const _nodes = ['log', 'subjects', 'rev', 'prefs'];
const _stranger = '11111111-2222-4333-8444-555555555555';

void _raise(Json meta) => meta['rev'] = (meta['rev']! as int) + 1;

/// Random changes, as the phone, the guard and other processes make them.
class _Changes {
  new(this.rig);

  final RelayRig rig;
  final writes = <List<Object?>>[];
  final done = <String>{};
  final _ids = UlidGenerator(random: chance);

  Directory get _data => rig.lesson.root;
  SubjectStore get _subjects => rig.engine.all.subjects;

  Future<void> _write(String path, Object? value) async {
    writes.add([path, value]);
    await rig.tree.put(path, value);
  }

  void _log(Json event, {int? idAt}) {
    final all = {'dev': rigWorker, 'eid': _ids.next(at: idAt ?? rig.ms)};
    final file = File('${_data.path}/log.jsonl');
    final text = file.readAsStringSync();
    writeText(file, '$text${jsonEncode({...all, 'at': rig.ms, ...event})}\n');
  }

  (String, String) _card() {
    final subject = one(_subjects.subjects(withArchived: true));
    return (subject, one([..._subjects.cards(subject).keys]));
  }

  void _edit(String subject, String name, void Function(Json data) change) {
    final file = File('${_data.path}/subjects/$subject/$name.json');
    final data = jsonDecode(file.readAsStringSync()) as Json;
    change(data);
    writeText(file, jsonEncode(data));
  }

  Future<void> make(String kind) async {
    done.add(kind);
    final (subject, card) = _card();
    switch (kind) {
      case 'phone':
        for (var left = 1 + chance.nextInt(9); left > 0; left--) {
          rig.lesson.now += 20;
          final (subject, card) = _card();
          final device = rarely(4) ? _stranger : rigPhone;
          await _write('log/$device/${_ids.next(at: rig.ms)}', {
            'k': one(['review', 'review', 'review', 'taught', 'junk']),
            's': subject,
            'c': card,
            'r': one([1, 3, 3, 4]),
            'rev': 1,
            'at': rig.ms,
            'dur_ms': one([1000, 20000, 90000]),
          });
        }
      case 'no device':
        await _write('log/who/${_ids.next(at: rig.ms)}', {'k': 'taught'});
      case 'taught':
        _log({'k': 'taught', 's': subject, 'c': card});
      case 'late':
        _log({
          'k': one(['taught', 'review']),
          's': subject,
          'c': card,
          'r': 3,
          'rev': 1,
        }, idAt: rig.ms - 9 * hour);
      case 'copied':
        _log({
          'k': 'taught',
          's': subject,
          'c': card,
          'dev': mergedDevice(subject, rigPhone),
        });
      case 'archive':
        _log({'k': 'subject_archive', 's': subject});
      case 'unarchive':
        _log({'k': 'subject_unarchive', 's': one(pickSubjects)});
      case 'merged':
        final into = one(_subjects.subjects());
        if (into == subject || _subjects.subjects().length < 3) return;
        final map = File('${_data.path}/subject_merges.json');
        final old = map.existsSync()
            ? jsonDecode(map.readAsStringSync())
            : <String, Object?>{};
        writeText(map, jsonEncode({...old as Json, subject: into}));
        _log({'k': 'subject_archive', 's': subject});
        Directory('${_data.path}/subjects/$subject')
            .deleteSync(recursive: true);
        await _write('prefs/current_subject', subject);
      case 'pick':
        await _write('prefs/current_subject', one([subject, 'No Id', 'gone']));
      case 'failed':
        _edit(subject, 'plan', (plan) {
          one((plan['modules']! as List<Object?>).cast<Json>()).addAll({
            'status': 'failed',
            'error': 'e',
            'error_kind': one(['claude_limit', 'claude_network', 'no_sources']),
          });
        });
        _edit(subject, 'meta', _raise);
      case 'no plan':
        _edit(subject, 'meta', (meta) {
          meta
            ..['status'] = 'failed'
            ..['error'] = 'e'
            ..['error_kind'] = 'claude_overloaded';
          _raise(meta);
        });
      case 'outage':
        OutageLog(
          _data,
          warn: printOnFailure,
        ).record('overloaded', rig.lesson.now);
      case 'phase':
        final file = rig.lesson.phase;
        if (file.existsSync() && rarely(2)) {
          file.deleteSync();
        } else {
          writePhase(file);
        }
      case 'newer':
        await _write('subjects/$subject/meta', {'rev': 50});
      case 'later':
        rig.lesson.now += one([60, 1000, 30000, 100000]);
    }
  }
}

const _kinds = [
  'phone', 'phone', 'phone', 'no device', 'taught', 'late', 'copied', //
  'archive', 'unarchive', 'merged', 'pick', 'failed', 'failed', 'no plan',
  'outage', 'phase', 'newer', 'later', 'later', 'later',
];

/// Without the ids: an event that is written again gets a random one.
Object? _withoutIds(Object? log) => switch (log) {
  final Map<Object?, Object?> devices => {
    for (final MapEntry(key: device, value: events) in devices.entries)
      device: switch (events) {
        final Map<Object?, Object?> events => [
          for (final id in events.keys.cast<String>().toList()..sort())
            events[id],
        ],
        _ => events,
      },
  },
  _ => log,
};

Json _plain(Object? seen) {
  final all = seen! as Json;
  final nodes = all['nodes']! as Json;
  final files = all['files']! as Json;
  return {
    ...all,
    'nodes': {...nodes, 'log': _withoutIds(nodes['log'])},
    'files': {
      for (final MapEntry(key: name, value: text) in files.entries)
        name: name.endsWith('log.jsonl')
            ? [
                for (final line in const LineSplitter().convert('$text'))
                  (jsonDecode(line) as Json)..remove('eid'),
              ]
            : text,
    },
  };
}

void main() {
  for (final half in ['first', 'second']) {
    test('each sync does what it does in Python, the $half lessons', () async {
      final mine = <List<Json>>[];
      final done = <String>{};
      for (var left = 4; left > 0; left--) {
        final rig = await RelayRig.open();
        final theirs = Directory.systemTemp.createTempSync('tutor_sync');
        addTearDown(() => theirs.deleteSync(recursive: true));
        changeFiles(theirs, filesIn(rig.home));
        final live = await LiveRtdb.start();
        addTearDown(live.close);
        final changes = _Changes(rig);
        final sync = SyncRig(rig);
        final steps = <Json>[];
        final seen = <Json>[];
        for (var at = 0; at < 30; at++) {
          final before = filesIn(rig.home);
          changes.writes.clear();
          rig.lesson.now += 60;
          for (
            var left = at == 0 ? 0 : 1 + chance.nextInt(3);
            left > 0;
            left--
          ) {
            await changes.make(one(_kinds));
          }
          final after = filesIn(rig.home);
          final restarts = at == 0 || rarely();
          steps.add({
            'now': rig.lesson.now,
            'files': {
              for (final name in {...before.keys, ...after.keys})
                if (before[name] != after[name]) name: after[name],
            },
            'writes': [...changes.writes],
            'restarts': restarts,
          });
          if (restarts) {
            await sync.restart();
          } else {
            await sync.sync.sync();
          }
          expect(rig.logged, isEmpty);
          seen.add(
            jsonDecode(
              jsonEncode({
                'nodes': {for (final name in _nodes) name: await rig.at(name)},
                'files': filesIn(rig.home),
                'units': [
                  for (final (subject, module) in sync.queue.units)
                    [subject, module],
                ],
                'stats': sync.paid,
              }),
            ) as Json,
          );
        }
        done.addAll(changes.done);
        mine.add(seen);
        final asked = {
          // Each with its own key and phase file.
          'key': '${theirs.path}/key',
          'phase': '${theirs.path}/phase',
          'pages': <String, String>{},
          'lessons': [
            {
              'home': theirs.path,
              'root': '${theirs.path}/data',
              'url': live.url,
              'worker': rigWorker,
              'nodes': _nodes,
              'steps': steps,
            },
          ],
        };
        await beside(() async {
          final answer = await askPython('sync_twin.py', asked);
          final [theirs as List<Object?>] = answer! as List<Object?>;
          for (final (step, other) in theirs.indexed) {
            expect(
              differenceOf(_plain(seen[step]), _plain(other)),
              isNull,
              reason: 'lessons left $left, step $step: ${steps[step]}',
            );
          }
        });
      }
      expect(done, {..._kinds});
      final all = [for (final seen in mine) ...seen];
      final units = [for (final one in all) ...one['units']! as List<Object?>];
      expect(units, contains(contains('m0')), reason: 'no cards were queued');
      expect(units, contains(contains('')), reason: 'no plan was queued');
      expect(all.map((one) => one['stats']), contains(greaterThan(0)));
    });
  }
}
