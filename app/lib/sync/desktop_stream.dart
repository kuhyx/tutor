/// The desktop page's live listens, served by the PC's own server
/// (`GET /api/mirror/...`, DOCS-contract §9) instead of Firebase.
///
/// The PC writes `live`, `presence/workers`, `sessions/{sid}` and the
/// `requests` results itself, so it can tell its own page of them at once,
/// with Firebase slow, down or out of reach. Every other listen (`rev`,
/// the catalog) still goes to Firebase. A server without the route (an
/// older one, or one run with no relay) answers 404; from then on every
/// listen goes to Firebase as before.
library;

import 'dart:async';

import 'package:rtdb_relay/rtdb_relay.dart' as relay;
import 'package:tutor/model/ids.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_stream.dart';

/// Reads the PC's local copy: plain values, no token, no seal.
class LocalMirrorClient extends RtdbClient {
  /// A client on [base] (the desktop page's own origin), sharing [remote]'s
  /// HTTP client.
  new(this.base, RtdbClient remote)
    : super(
        databaseUrl: base.toString(),
        idToken: remote.idToken,
        httpClient: remote.httpClient,
      );

  /// The same on [base] through [httpClient] (the phone server's bearer).
  new on(this.base, {required RtdbClient remote, required super.httpClient})
    : super(databaseUrl: base.toString(), idToken: remote.idToken);

  /// The page's own server.
  final Uri base;

  @override
  Future<Uri> uri(String path, {Map<String, String> query = const {}}) async {
    final target = base.resolve('/api/mirror/$path.json');
    return query.isEmpty ? target : target.replace(queryParameters: query);
  }

  /// The PC sends plain values: nothing to open.
  @override
  String? e2eRel(String path) => null;
}

/// [RtdbStream] that takes the PC-written listens from the PC itself.
class DesktopStream extends RtdbStream {
  /// Remote listens go through [client]; local ones through [local].
  new(super.client, this.local, {super.sleep});

  /// The local listens' transport.
  final RtdbStream local;

  /// Set once the server shows it has no local listens (404).
  bool _remoteOnly = false;

  /// Whether [path] is one the PC serves itself.
  static bool isLocal(String path) =>
      path == Paths.live ||
      path == Paths.workers ||
      path == Paths.requests ||
      path.startsWith('${Paths.root}/sessions/');

  @override
  Stream<relay.RtdbEvent> listen(
    String path, {
    Map<String, String> query = const {},
  }) {
    if (_remoteOnly || !isLocal(path)) {
      return super.listen(path, query: query);
    }
    late final StreamController<relay.RtdbEvent> out;
    StreamSubscription<relay.RtdbEvent>? sub;
    Stream<relay.RtdbEvent> remote() => super.listen(path, query: query);
    void follow(Stream<relay.RtdbEvent> events, {required bool here}) {
      sub = events.listen(
        (event) {
          if (here && _missing(event)) {
            // No local listens on this server: Firebase, now and from now on.
            _remoteOnly = true;
            unawaited(sub?.cancel());
            follow(remote(), here: false);
            return;
          }
          out.add(event);
        },
        onError: out.addError,
        onDone: out.close,
      );
    }

    out = StreamController<relay.RtdbEvent>(
      onListen: () => follow(local.listen(path, query: query), here: true),
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  static bool _missing(relay.RtdbEvent event) =>
      event is relay.RtdbDisconnected &&
      event.error is RtdbError &&
      (event.error! as RtdbError).status == 404;
}
