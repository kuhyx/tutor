/// The log of what he learned, both ways: what the other devices wrote comes
/// here, and what this worker wrote goes to the database.
library;

import 'dart:convert';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/log_order.dart';
import 'package:tutor_server/src/merge_absorb.dart';
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';

/// Keeps the log of [all] and the node `log` the same.
class LogMirror {
  /// The own events are those of the device [own].
  new(this._tree, this.all, this.own);

  final Tree _tree;

  /// Has the log.
  final Curriculum all;

  /// The device id of this worker.
  final String own;

  final Map<String, String> _newest = {}; // by device, the id of its last event
  final Set<String> _sent = {};

  /// This worker, and the devices of the history that a merge copied.
  Set<String> _ownDevices(List<Json> events) => {
    own,
    for (final event in events)
      if (event['dev'] case final String device
          when device.startsWith(mergedDevicePrefix))
        device,
  };

  /// Learns what the database has of the own events.
  Future<void> startup() async {
    for (final device in _ownDevices(all.log.read())) {
      final there = await _tree.get(
        'log/$device',
        query: const {'shallow': 'true'},
      );
      if (there is Map) _sent.addAll(there.keys.cast());
    }
  }

  /// Takes the new events of every other device.
  Future<void> pull() async {
    final devices = await _tree.get('log', query: const {'shallow': 'true'});
    if (devices is! Map) return;
    for (final device in devices.keys.cast<String>().toList()..sort()) {
      if (device == own || !isDeviceId(device)) continue;
      final events = await _tree.get(
        'log/$device',
        query: {
          'orderBy': r'"$key"',
          if (_newest[device] case final last?) 'startAt': jsonEncode(last),
        },
      );
      if (events is! Map || events.isEmpty) continue;
      all.log.mirror(device, events.cast());
      _newest[device] = events.keys.cast<String>().reduce(
        (one, other) => compareByCodePoint(one, other) >= 0 ? one : other,
      );
    }
  }

  /// Sends the own events that the database does not have.
  ///
  /// A reader never looks below the newest id it saw. So an event that another
  /// process wrote with an older id is written again with a new one first.
  Future<void> push() async {
    all.log.append(
      freshCopies(
        all.log.read(),
        own,
        all.clock(),
        all.events.ids,
        warn: all.warn,
      ),
    );
    final events = all.log.read();
    for (final device in _ownDevices(events)) {
      final fresh = {
        for (final event in events)
          if (event['dev'] == device && !_sent.contains(event['eid']))
            event['eid']! as String: {...event}
              ..remove('dev')
              ..remove('eid'),
      };
      if (fresh.isEmpty) continue;
      await _tree.patch('log/$device', fresh);
      _sent.addAll(fresh.keys);
    }
  }
}
