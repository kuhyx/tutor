/// A copy of the tutor's tree in this process: what this worker wrote, or was
/// seeded with. Its listeners get the events that the database would send.
///
/// Paths are those of `Tree`: below `tutor/v1-e2e`, without a slash in front.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/store.dart';

/// Whether [path] is [above] or a node below it.
bool isWithin(String path, String above) =>
    above.isEmpty || path == above || path.startsWith('$above/');

/// [value] as the database stores it at the time [ms]: with its own time
/// filled in, without nulls and empty maps.
Object? asStored(Object? value, int ms) => switch (value) {
  {'.sv': 'timestamp'} => ms,
  final Map<dynamic, dynamic> map => _filled({
    for (final MapEntry(:key, :value) in map.entries)
      '$key': ?asStored(value, ms),
  }),
  final List<dynamic> list => [for (final one in list) asStored(one, ms)],
  _ => value,
};

Json? _filled(Json map) => map.isEmpty ? null : map;

Object? _under(Object? written, Object? seed) {
  if (written is! Json || seed is! Json) return written ?? seed;
  return {
    ...seed,
    for (final MapEntry(:key, :value) in written.entries)
      key: _under(value, seed[key]),
  };
}

class _Listener {
  new(this.path, this.startAt);

  final String path;
  final String? startAt;
  final StreamController<RtdbEvent> events = StreamController();

  /// [data] of the listened node, without the keys before [startAt].
  Object? ranged(Object? data) => startAt == null || data is! Json
      ? data
      : _filled({
          for (final MapEntry(:key, :value) in data.entries)
            if (key.compareTo(startAt!) >= 0) key: value,
        });
}

/// The copy. Its values are never changed in place, so they may be handed out.
class Mirror {
  Object? _root;
  final Set<String> _known = {};
  final List<_Listener> _listeners = [];

  /// How many listen now.
  int get listeners => _listeners.length;

  /// The value at [path]; null when there is none.
  Object? at(String path) => getAt(_root, path);

  /// Whether [path] or a node above it was written or seeded.
  bool knows(String path) => _known.any((one) => isWithin(path, one));

  void _set(String path, Object? value) {
    // What is not there cannot go: a number above it stays.
    if (value != null || at(path) != null) _root = setAt(_root, path, value);
    _known.add(path);
  }

  /// Sets [path] to [value] and tells the listeners.
  void put(String path, Object? value) {
    _set(path, value);
    _tell(path, value, isPatch: false);
  }

  /// Sets each of [children] below [path] and tells the listeners.
  void patch(String path, Json children) {
    children.forEach((key, value) => _set('$path/$key', value));
    _tell(path, children, isPatch: true);
  }

  /// Seeds [path] with [value] where nothing was written.
  void fill(String path, Object? value) => put(path, _under(at(path), value));

  /// What happens at [path], the value of now first. With [startAt] only its
  /// keys from there on.
  Stream<RtdbEvent> listen(String path, {String? startAt}) {
    final listener = _Listener(path, startAt);
    listener.events
      ..onCancel = (() => _listeners.remove(listener))
      ..add(RtdbPut('/', listener.ranged(at(path))));
    _listeners.add(listener);
    return listener.events.stream;
  }

  void _tell(String path, Object? data, {required bool isPatch}) {
    for (final listener in _listeners) {
      final event = _eventFor(listener, path, data, isPatch: isPatch);
      if (event != null) listener.events.add(event);
    }
  }

  RtdbEvent? _eventFor(
    _Listener listener,
    String path,
    Object? data, {
    required bool isPatch,
  }) {
    final top = listener.path;
    if (!isWithin(path, top)) {
      // A write above the node: its value is sent whole.
      return isWithin(top, path)
          ? RtdbPut('/', listener.ranged(at(top)))
          : null;
    }
    final below = path.substring(top.length); // "/key/..." or nothing
    if (below.isNotEmpty) {
      final key = below.split('/')[1];
      if (listener.startAt case final start? when key.compareTo(start) < 0) {
        return null;
      }
      return isPatch ? RtdbPatch(below, data! as Json) : RtdbPut(below, data);
    }
    final ranged = listener.ranged(data);
    if (!isPatch) return RtdbPut('/', ranged);
    return ranged is Json && ranged.isNotEmpty ? RtdbPatch('/', ranged) : null;
  }
}
