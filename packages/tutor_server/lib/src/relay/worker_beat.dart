/// The heartbeat of the worker, and how far its clock is off.
///
/// `DOCS-contract.md` §5 and §7.
///
/// The app says "PC offline" when the beats stop, by its own clock. The
/// database answers each beat with its time, which shows how far this PC is
/// off; this is logged once per hour.
library;

import 'dart:io';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart' hide RequestServer;
import 'package:tutor_server/src/relay/request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/request_server.dart';
import 'package:tutor_server/src/relay/session_nodes.dart';
import 'package:tutor_server/src/store.dart';

/// The time between two beats.
const beatEvery = Duration(seconds: 30);

const _skewLimit = 5000;
const double _warnEvery = 3600;

/// Says that this worker is there.
class WorkerBeat {
  /// It began now. [_server] knows what each lane serves.
  new(this._parts, this._server) : started = msOf(_parts.now());

  final RelayParts _parts;
  final RequestServer _server;

  /// When the worker began, in ms.
  final int started;

  /// By how many ms the database is ahead of this PC.
  int skew = 0;
  double _warnedAt = double.negativeInfinity;

  String get _path => 'presence/workers/${_parts.worker}';

  /// What a beat writes.
  Json node() => {
    'host': Platform.localHostname,
    'pid': pid,
    'version': '1',
    'started': started,
    'beat': kServerTime,
    'lanes': {for (final lane in Lane.values) lane.name: _server.current[lane]},
    'skew_ms': skew,
  };

  /// Writes one beat.
  Future<void> beat() async {
    final sent = _parts.now();
    final stored = await _parts.tree.put(_path, node());
    final back = _parts.now();
    if (stored case {'beat': final int server}) {
      skew = server - msOf((sent + back) / 2);
      if (skew.abs() <= _skewLimit || back - _warnedAt <= _warnEvery) return;
      _warnedAt = back;
      _parts.log(
        'WARNING',
        'the clock of this PC is ${-skew} ms off that of the database; '
            'the times of the learner are by the database, those of the tutor '
            'by this clock',
      );
    }
  }

  /// Takes the beat away.
  Future<void> leave() => _parts.tree.delete(_path);
}
