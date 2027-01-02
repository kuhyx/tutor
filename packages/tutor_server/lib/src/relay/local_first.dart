/// Local first: each write of this worker lands in a copy in this process
/// before the database.
///
/// The page on this PC listens to the copy, so its lesson never waits for the
/// database. A write that the database cannot take is kept and sent later; the
/// caller goes on as if it had landed. The phone sees it then.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/relay/mirror.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';

/// The waits before the kept writes are tried again; the last one repeats.
const _waits = [
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
  Duration(seconds: 30),
];
const _lastTry = Duration(seconds: 5);
const _busy = {408, 429}; // timeout, too many requests

/// Whether [error] may pass by itself.
bool isPassing(RtdbError error) =>
    error.isTransient || _busy.contains(error.status);

/// The tree that this worker writes: its copy first, the database when it can.
class LocalFirst extends Tree {
  /// [now] is the clock, in seconds.
  new(
    super.client, {
    required this.now,
    required this.log,
    this.waits = _waits,
    super.sleep,
  });

  /// The clock, in seconds.
  final double Function() now;

  /// Takes what was kept, sent and dropped.
  final RelayLog log;

  /// The waits between two tries of the kept writes.
  final List<Duration> waits;

  /// The copy.
  final Mirror mirror = Mirror();

  /// What each plain read got last, for the time without a database.
  final Map<String, Object?> _lastRead = {};

  /// The paths whose writes are kept, the oldest first.
  Set<String> _kept = {};
  bool _isOffline = false;
  bool _isClosed = false;
  Timer? _retry;

  /// Whether writes are kept now.
  bool get isOffline => _isOffline;

  /// The paths whose writes are kept, the oldest first.
  List<String> get kept => _kept.toList();

  Object? _stored(Object? value) => asStored(value, msOf(now()));

  @override
  Future<Object?> get(
    String path, {
    Map<String, String> query = const {},
  }) async {
    final Object? value;
    try {
      value = await super.get(path, query: query);
    } on RtdbError catch (error) {
      if (query.isNotEmpty || !isPassing(error)) rethrow;
      if (mirror.knows(path)) return mirror.at(path);
      if (!_lastRead.containsKey(path)) rethrow;
      log(
        'WARNING',
        'no database (${describeError(error)}); $path is what it was before',
      );
      return _lastRead[path];
    }
    if (query.isEmpty) _lastRead[path] = value;
    return value;
  }

  /// Does [write] now, or keeps the writes to [paths] for later.
  Future<T?> _sendOrKeep<T>(
    Iterable<String> paths,
    Future<T> Function() write,
  ) async {
    if (!_isOffline) {
      try {
        return await write();
      } on RtdbError catch (error) {
        if (!isPassing(error)) rethrow;
        _isOffline = true;
        log(
          'WARNING',
          'no database (${describeError(error)}); writes are kept for later',
        );
      }
    }
    paths.forEach(_keep);
    _tryLater(0);
    return null;
  }

  @override
  Future<Object?> put(String path, Object? value) async {
    final local = _stored(value);
    mirror.put(path, local);
    return await _sendOrKeep<Object?>([path], () => super.put(path, value)) ??
        local;
  }

  @override
  Future<void> patch(String path, Json values) async {
    final stored = _stored(values);
    final kept = stored is Json ? stored : const <String, dynamic>{};
    mirror.patch(path, {for (final key in values.keys) key: kept[key]});
    await _sendOrKeep([
      for (final key in values.keys) '$path/$key',
    ], () => super.patch(path, values));
  }

  @override
  Future<void> delete(String path) async {
    mirror.put(path, null);
    await _sendOrKeep([path], () => super.delete(path));
  }

  /// A conditional write is a race with other workers, so the database decides
  /// and the copy follows.
  @override
  Future<ConditionalResult> putIfMatch(
    String path,
    Object? value,
    String etag,
  ) async {
    final result = await super.putIfMatch(path, value, etag);
    if (result.ok) mirror.put(path, _stored(value));
    return result;
  }

  @override
  Future<ConditionalResult> deleteIfMatch(String path, String etag) async {
    final result = await super.deleteIfMatch(path, etag);
    if (result.ok) mirror.put(path, null);
    return result;
  }

  @override
  void saw(String path, Object? value) => mirror.put(path, _stored(value));

  bool _isKept(String path) => _kept.any((one) => isWithin(path, one));

  void _keep(String path) {
    if (_isKept(path)) return;
    _kept
      ..removeWhere((one) => isWithin(one, path))
      ..add(path);
  }

  void _tryLater(int attempt) {
    if (_isClosed || (_retry?.isActive ?? false)) return;
    final wait = waits[attempt < waits.length ? attempt : waits.length - 1];
    _retry = Timer(wait, () async {
      if (!await flush()) _tryLater(attempt + 1);
    });
  }

  /// Sends each kept write as the copy has it now; false while the database is
  /// still away.
  Future<bool> flush() async {
    while (_kept.isNotEmpty) {
      final path = _kept.first;
      // Taken out first: a write that comes meanwhile is kept anew.
      _kept.remove(path);
      final value = mirror.at(path);
      try {
        await (value == null ? super.delete(path) : super.put(path, value));
      } on RtdbError catch (error) {
        if (isPassing(error)) {
          if (!_isKept(path)) {
            _kept = {path, ..._kept.where((one) => !isWithin(one, path))};
          }
          return false;
        }
        log(
          'WARNING',
          'the kept write to $path is refused and dropped: '
              '${describeError(error)}',
        );
      }
    }
    if (_isOffline) log('WARNING', 'the database is back, all is sent');
    _isOffline = false;
    return true;
  }

  /// Tries the kept writes once more, then ends the connection.
  @override
  Future<void> close() async {
    _isClosed = true;
    _retry?.cancel();
    if (_kept.isNotEmpty) {
      await flush().timeout(_lastTry, onTimeout: () => false);
      if (_kept.isNotEmpty) log('ERROR', 'never sent: ${_kept.join(', ')}');
    }
    await super.close();
  }
}
