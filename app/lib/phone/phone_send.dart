/// Which requests the phone takes, and how the app knows whether one ever
/// left for the PC.
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:tutor/model/request.dart';
import 'package:tutor/sync/rtdb_client.dart';

/// The kinds the phone's server answers; all others wait for the PC.
const Set<RequestKind> phoneKinds = {
  RequestKind.sessionStart,
  RequestKind.sessionResume,
  RequestKind.message,
  RequestKind.next,
  RequestKind.stop,
  RequestKind.followUpOpen,
  RequestKind.cardDone,
  RequestKind.drillNext,
  RequestKind.drillAnswer,
  RequestKind.readNext,
  RequestKind.readRate,
};

/// These only make sense where their session is.
const Set<RequestKind> ownSessionOnly = {
  RequestKind.stop,
  RequestKind.followUpOpen,
  RequestKind.cardDone,
};

/// These move to a new session on the same card when theirs is not there.
const Set<RequestKind> movable = {
  RequestKind.message,
  RequestKind.next,
  RequestKind.sessionResume,
};

// The words of an error that came before anything was sent.
bool _unreached(String text) =>
    text.contains('Failed host lookup') ||
    text.contains('Connection refused') ||
    text.contains('Network is unreachable');

/// Whether the screen that asked still listens.
class Leaving {
  final Completer<void> _gone = Completer<void>();

  /// It stopped listening.
  bool get left => _gone.isCompleted;

  /// Ends when it does.
  Future<void> get gone => _gone.future;

  /// It no longer listens.
  void leave() {
    if (!left) _gone.complete();
  }
}

/// The PC client's transport. The client tries a PUT again by itself and
/// reports the last try only; this keeps what the earlier ones may have sent.
class SendWatch extends http.BaseClient {
  /// Watches [_inner].
  new(this._inner);

  final http.Client _inner;
  final Set<String> _maybe = {};

  /// Whether any PUT of request [rid] may have reached the server.
  bool maybeSent(String rid) =>
      _maybe.any((path) => path.contains('/requests/$rid/'));

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      return await _inner.send(request);
    } on http.ClientException catch (error) {
      if (request.method == 'PUT' && !_unreached(error.message)) {
        _maybe.add(request.url.path);
      }
      rethrow;
    }
  }
}

/// Whether [error] shows that the PUT never reached the server.
bool neverLeft(Object error) {
  if (error is! RtdbError) return false;
  final text = '$error';
  if (!text.contains('network error: ')) return false;
  // Without the method it was the token refresh before the request.
  return !text.contains('network error: PUT ') || _unreached(text);
}
