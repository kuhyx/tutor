/// The app's listens while the phone's server may serve: `live` follows the
/// side that serves, a session the side that has it. Everything else, also the
/// worker presence (the PC's own), stays with Firebase.
library;

import 'dart:async';

import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_sessions.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/sync/rtdb_stream.dart';

/// [RtdbStream] that moves open listens when the side changes.
class PhoneStream extends RtdbStream {
  /// Listens to [pc], or to the server of [mode].
  new(this.pc, this.mode, this.sessions) : super(pc.client);

  /// The listens without phone mode.
  final RtdbStream pc;

  /// Who serves.
  final PhoneMode mode;

  /// Whose each session is.
  final PhoneSessions sessions;

  static const String _sessionsAt = '${Paths.root}/sessions/';

  // While a dead server is replaced, [from] stays.
  RtdbStream _source(String path, RtdbStream? from) {
    final phone = path.startsWith(_sessionsAt)
        ? sessions.onPhone(path.substring(_sessionsAt.length))
        : mode.side.value == PhoneSide.phone;
    if (!phone) return pc;
    return mode.server?.stream ?? from ?? pc;
  }

  @override
  Stream<RtdbEvent> listen(
    String path, {
    Map<String, String> query = const {},
  }) {
    final session = path.startsWith(_sessionsAt);
    if (!session && path != Paths.live) {
      return pc.listen(path, query: query);
    }
    late final StreamController<RtdbEvent> out;
    StreamSubscription<RtdbEvent>? sub;
    RtdbStream? from;
    Object? tree;
    void follow() {
      final next = _source(path, from);
      if (identical(next, from)) return;
      from = next;
      unawaited(sub?.cancel());
      tree = null;
      sub = next.listen(path, query: query).listen((event) {
        if (session && (event is RtdbPut || event is RtdbPatch)) {
          tree = applyEvent(tree, event);
          _note(path.substring(_sessionsAt.length), tree);
        }
        out.add(event);
      }, onError: out.addError);
    }

    out = StreamController<RtdbEvent>(
      onListen: () {
        mode.side.addListener(follow);
        mode.serving.addListener(follow);
        sessions.moves.addListener(follow);
        follow();
      },
      onCancel: () async {
        mode.side.removeListener(follow);
        mode.serving.removeListener(follow);
        sessions.moves.removeListener(follow);
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  void _note(String sid, Object? tree) {
    final meta = tree is Json ? tree['meta'] : null;
    if (meta is! Json) return;
    final subject = meta['subject'];
    final card = meta['card'];
    final id = card is Json ? card['id'] : null;
    sessions.note(
      sid,
      subject: subject is String ? subject : null,
      card: id is String ? id : null,
    );
  }
}
