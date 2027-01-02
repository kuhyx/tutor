/// Pays Anki reviews as soon as a phone has synced them.
library;

import 'dart:async';
import 'dart:io';

import 'package:tutor_server/src/anki/collection.dart';

/// Sees each write to a collection.
///
/// It watches the folder, not the files: SQLite deletes its log and makes it
/// anew, and a full sync replaces the database.
class AnkiWatch {
  /// Calls [pay] at [start] and after each write to [collection].
  new(
    this.collection,
    this.pay, {
    this.quiet = const Duration(milliseconds: 20),
    this.longest = const Duration(milliseconds: 500),
    this.again = const Duration(seconds: 30),
  });

  /// What it watches.
  final AnkiCollection collection;

  /// Runs once at a time.
  final Future<void> Function() pay;

  /// A sync is over when nothing was written for so long.
  final Duration quiet;

  /// After so long it pays although the sync goes on.
  final Duration longest;

  /// The wait before it looks again for a folder that it cannot watch.
  final Duration again;

  StreamSubscription<FileSystemEvent>? _events;
  Timer? _later;
  Stopwatch? _waiting;
  Future<void> _last = Future.value();
  String _mark = '';
  String _problem = '';
  bool _isStopped = false;

  /// Watches from now on. What came while the server was down is paid at once.
  void start() {
    if (_isStopped) return;
    final folder = collection.file.parent;
    _payIfNew();
    if (!folder.existsSync()) {
      _rest('there is no folder ${folder.path}');
      return;
    }
    _events = folder.watch().listen(
      _see,
      onError: (Object error) => _rest('$error'),
      onDone: () => _rest('the folder ${folder.path} is gone'),
      cancelOnError: true,
    );
    _problem = '';
  }

  /// Ends when the last pay has ended.
  Future<void> stop() {
    _isStopped = true;
    _later?.cancel();
    unawaited(_events?.cancel());
    return _last;
  }

  /// Looks again later; until then a change waits.
  void _rest(String problem) {
    if (_isStopped) return;
    if (problem != _problem) collection.warn('cannot watch Anki: $problem');
    _problem = problem;
    unawaited(_events?.cancel());
    _later?.cancel();
    _later = Timer(again, start);
  }

  void _see(FileSystemEvent event) {
    final moved = event is FileSystemMoveEvent ? event.destination : null;
    final files = {collection.file.path, collection.log.path};
    if (!files.contains(event.path) && !files.contains(moved)) return;
    final waiting = _waiting ??= Stopwatch()..start();
    if (waiting.elapsed >= longest) return; // the timer that runs is the last
    _later?.cancel();
    _later = Timer(quiet, _payIfNew);
  }

  void _payIfNew() {
    _waiting = null;
    final mark = collection.mark;
    if (mark == _mark) return;
    _mark = mark;
    _last = _last.then((_) => _paySafely());
  }

  /// The next write has to pay although this one could not.
  Future<void> _paySafely() async {
    try {
      await pay();
    } on Object catch (error) {
      collection.warn('no credit for Anki: $error');
    }
  }
}
