/// Syncs at once when another device writes, as a review that was rated on the
/// phone. The sync of each minute is only the fallback.
///
/// An event says that there is news and nothing more: the sync reads the node
/// itself. What comes while it runs makes one more sync, however much it is.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';

/// Turns the events of `log` or `phone` into syncs.
class LogWake {
  /// The writes of the worker [own] are its own pushes: they wake nothing, or
  /// each sync would start the next.
  new(this.own, this._sync, {required this.log});

  /// The device id of this worker.
  final String own;

  /// Takes a line for a sync that failed.
  final RelayLog log;

  final Future<void> Function() _sync;
  bool _isDumped = false;
  bool _isDue = false;
  bool _isRunning = false;

  /// Takes one event of the node.
  void take(RtdbEvent event) {
    if (!_isNews(event)) return;
    _isDue = true;
    if (!_isRunning) unawaited(_drain());
  }

  bool _isForeign(String path) =>
      path.split('/').where((part) => part.isNotEmpty).first != own;

  bool _isNews(RtdbEvent event) {
    final (path, data) = switch (event) {
      RtdbPut(:final path, :final data) => (path, data),
      RtdbPatch(:final path, :final data) => (path, data),
      _ => ('', null),
    };
    if (path.replaceAll('/', '').isNotEmpty) return _isForeign(path);
    if (event is RtdbPut) {
      // The whole node: at the start all is synced already, and later the
      // stream was away for a while.
      final wasDumped = _isDumped;
      _isDumped = true;
      return wasDumped;
    }
    return data is Map && data.keys.any((key) => _isForeign('$key'));
  }

  Future<void> _drain() async {
    _isRunning = true;
    while (_isDue) {
      _isDue = false;
      try {
        await _sync();
      } on Object catch (error) {
        log('WARNING', 'the sync after a write failed: $error');
      }
    }
    _isRunning = false;
  }
}
