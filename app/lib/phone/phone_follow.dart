/// A request on the phone's server, also across a server that died.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/relay/request_relay.dart';

//// Sends [request] to the phone's server, and once more to each new server
/// that replaces one that died (the same rid is never answered twice there).
Stream<RelayStatus> onPhoneServer(
  PhoneMode mode,
  PendingRequest request,
) async* {
  var failed = false;
  for (;;) {
    final server = await mode.start();
    if (server == null) {
      yield const RelayNotSent(PhoneServerException('start'));
      return;
    }
    var again = false;
    await for (final status in _whileServing(mode, server, request)) {
      if (status case RelayNotSent(error: PhoneServerException())) {
        if (!identical(mode.server, server)) {
          again = true;
          break;
        }
        if (!failed) {
          // Gone: a new start has a new port and token.
          failed = again = true;
          mode.lost(server);
          break;
        }
      }
      yield status;
    }
    if (!again) return;
  }
}

// [request] on [server], ended as not sent when another one serves: the
// old one's listen would stay silent for ever.
Stream<RelayStatus> _whileServing(
  PhoneMode mode,
  PhoneServer server,
  PendingRequest request,
) {
  late final StreamController<RelayStatus> out;
  StreamSubscription<RelayStatus>? sub;
  late final VoidCallback check;
  Future<void> stop() async {
    mode.serving.removeListener(check);
    unawaited(sub?.cancel());
  }

  void end() {
    unawaited(stop());
    if (!out.isClosed) unawaited(out.close());
  }

  check = () {
    if (identical(mode.server, server) || out.isClosed) return;
    out.add(const RelayNotSent(PhoneServerException('/api/relay')));
    end();
  };
  out = StreamController<RelayStatus>(
    onListen: () {
      mode.serving.addListener(check);
      sub = server.relay.resend(request).listen(out.add, onDone: end);
      check();
    },
    onCancel: stop,
  );
  return out.stream;
}
