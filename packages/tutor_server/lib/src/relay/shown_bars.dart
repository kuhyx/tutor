/// Which sessions show a LeetCode bar in the database, and how old it is.
library;

import 'dart:convert';

import 'package:tutor_server/src/store.dart';

/// The guard is asked again after this time.
const _refresh = Duration(seconds: 60);

/// Takes note of each bar that is published.
class ShownBars {
  /// None yet; [elapsed] is a clock that only goes ahead.
  new([Duration Function()? elapsed]) : _elapsed = elapsed ?? _watch();

  final Duration Function() _elapsed;
  final Map<String, Json> _shown = {};
  final Set<String> _running = {};
  Duration? _askedAt;

  /// Session [id] shows [bar] now. To make one, the guard was asked.
  void shows(String id, Json? bar) {
    if (bar == null) {
      _shown.remove(id);
    } else {
      _shown[id] = bar;
      _askedAt = _elapsed();
    }
  }

  /// Session [id] was published, and [isRunning] says whether it goes on.
  void runs(String id, {required bool isRunning}) =>
      isRunning ? _running.add(id) : _running.remove(id);

  /// Whether the bar of [id] may be made again.
  bool isDue(String id) => switch (_askedAt) {
    _ when !_running.contains(id) => false,
    null => true,
    final asked => _elapsed() - asked >= _refresh,
  };

  /// Whether [id] shows something else than [bar].
  bool isNews(String id, Json? bar) =>
      jsonEncode(bar) != jsonEncode(_shown[id]);

  /// The sessions with a bar that is over: all but [live], if that one runs.
  List<String> besides(String live) => [
    for (final id in _shown.keys)
      if (id != live || !_running.contains(id)) id,
  ];
}

/// A clock that starts now.
Duration Function() _watch() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}
