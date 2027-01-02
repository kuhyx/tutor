/// The curriculum sync of a [RelayRig], which makes no card.
library;

import 'dart:io';

import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_log.dart';
import 'package:tutor_server/src/outage_retry.dart';
import 'package:tutor_server/src/relay/build_queue.dart';
import 'package:tutor_server/src/relay/curriculum_sync.dart';
import 'package:tutor_server/src/relay/publisher.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/unit_credit.dart';

import 'relay_rig.dart';

class _Counting implements Publisher {
  int paid = 0;

  @override
  Future<void> stats() async => paid++;

  @override
  Object? noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// Its sync and its queue.
class SyncRig {
  new(this.rig);

  final RelayRig rig;
  final _publisher = _Counting();

  /// What makes the cards, once the queue is started.
  Future<void> Function(BuildUnit unit) make = (_) async {};

  late BuildQueue queue;
  late CurriculumSync sync;

  /// How often the minutes of today were shown anew.
  int get paid => _publisher.paid;

  /// As when the worker starts.
  Future<void> restart() async {
    final all = rig.engine.all;
    queue = BuildQueue(
      building: OneByOne(),
      make: (unit) => make(unit),
      isHidden: (subject) => all.archived().contains(subject),
      log: rig.log,
    );
    sync = CurriculumSync(
      RelayParts(
        tree: rig.tree,
        engine: rig.engine,
        publisher: _publisher,
        done: rig.done,
        serving: rig.parts.serving,
        worker: rigWorker,
        now: () => rig.lesson.now,
        log: rig.log,
      ),
      credit: UnitCredit(rig.lesson.ledger),
      queue: queue,
      retry: OutageRetry(all, OutageLog(rig.lesson.root, warn: (_) {})),
    );
    await sync.startup();
  }
}

/// The text of each file under [home], by its path there; the bytes of an
/// image as text.
Map<String, String> filesIn(Directory home) => {
  for (final file in home.listSync(recursive: true).whereType<File>())
    file.path.substring(home.path.length + 1): _images.hasMatch(file.path)
        ? '${file.readAsBytesSync()}'
        : file.readAsStringSync(),
};

final _images = RegExp(r'\.(png|jpg|webp)$');

/// Writes a new file in the place of [file], so that no cache keeps the old.
void writeText(File file, String text) {
  file.parent.createSync(recursive: true);
  File('${file.path}.new')
    ..writeAsStringSync(text)
    ..renameSync(file.path);
}

/// Writes [files] under [home].
void changeFiles(Directory home, Map<String, String> files) {
  for (final MapEntry(key: name, value: text) in files.entries) {
    writeText(File('${home.path}/$name'), text);
  }
}
