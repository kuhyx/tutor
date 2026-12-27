/// The one place that knows the routes of tutor's server on the phone
/// (`python -m tutor phone`, DOCS-contract-phone.md).
///
/// It runs on 127.0.0.1 in claude-phone's Debian and refuses every request
/// without `Authorization: Bearer <token>`: any app on the phone can reach the
/// loopback. The token and the login handed over in [PhoneServer.login] are
/// secrets: they are kept in memory only and never stand in an error text.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:tutor/model/json.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/sync/desktop_stream.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_stream.dart';
import 'package:tutor/util/ulid.dart';

/// What the phone server needs to read the subjects and send its work on.
@immutable
class PhoneLogin {
  /// Creates it.
  const new({
    required this.databaseUrl,
    required this.idToken,
    required this.key,
    this.namespace = '',
  });

  /// The database.
  final String databaseUrl;

  /// A short-lived id token (never the refresh token).
  final String idToken;

  /// The derived e2e key (32 bytes); null while the app has none.
  final List<int>? key;

  /// `sandbox/slotN` in a test build.
  final String namespace;

  /// When [idToken] ends (its `exp`), in ms; 0 when it cannot be read.
  int get expiresAtMs {
    final parts = idToken.split('.');
    if (parts.length != 3) return 0;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = claims is Json ? claims['exp'] : null;
      return exp is int ? exp * 1000 : 0;
    } on FormatException {
      return 0;
    }
  }

  /// The body of `POST /api/phone/login`.
  Json toJson() => {
    'v': 1,
    'database_url': databaseUrl,
    'id_token': idToken,
    'expires_at_ms': expiresAtMs,
    'key': key == null ? null : base64.encode(key!),
    'passphrase': null,
    'namespace': namespace,
  };

  /// Never the content.
  @override
  String toString() => 'PhoneLogin(hidden)';
}

/// `GET /api/phone/status`.
@immutable
class PhoneServerStatus {
  /// Creates it.
  const new({this.live, this.pending = 0, this.answers = 'none'});

  /// Reads the answer; unknown fields are ignored.
  factory fromJson(Json j) {
    final waiting = objOr(j, 'pending') ?? const <String, dynamic>{};
    final live = j['live'];
    final answers = j['answers'];
    return PhoneServerStatus(
      live: live is String ? live : null,
      pending: waiting.values.whereType<int>().fold(0, (a, b) => a + b),
      answers: answers is String ? answers : 'none',
    );
  }

  /// The session open on the phone.
  final String? live;

  /// How many sessions, subjects and events the PC has not got yet.
  final int pending;

  /// `phone_claude`, `phone_model` or `none`.
  final String answers;
}

/// `POST /api/phone/handover`.
typedef Handover = ({String? session, bool synced});

/// The phone server said no; [status] is null when it did not answer.
class PhoneServerException implements Exception {
  /// Creates it.
  const new(this.route, [this.status]);

  /// The route asked (no secrets: they travel in header and body).
  final String route;

  /// HTTP status.
  final int? status;

  /// A new start has a new token: ask claude-phone for the backend again.
  bool get gone => status == null || status == 401;

  /// A reply is still being written.
  bool get busy => status == 409;

  @override
  String toString() => 'PhoneServerException($route, $status)';
}

/// Adds the bearer to every request, and sends none to another address.
class BearerClient extends http.BaseClient {
  /// A client for the server at [base] only.
  new(this._inner, this.base, this._token);

  final http.Client _inner;

  /// The phone server's origin.
  final Uri base;
  final String _token;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.origin != base.origin) {
      throw http.ClientException('not the phone server', base);
    }
    request.headers['authorization'] = 'Bearer $_token';
    return _inner.send(request);
  }
}

/// Reads the phone server's copy, and writes nothing: a request the phone
/// server did not take must never reach Firebase, where the PC would answer
/// it a second time.
class PhoneMirrorClient extends LocalMirrorClient {
  /// A client on the server [base].
  new(super.base, {required super.remote, required super.httpClient})
    : super.on();

  @override
  Future<Object?> put(String path, Object? value) async =>
      throw const PhoneServerException('/api/relay');

  @override
  Future<void> patch(String path, Map<String, Object?> values) async =>
      throw const PhoneServerException('/api/relay');

  @override
  Future<void> delete(String path) async =>
      throw const PhoneServerException('/api/relay');
}

/// A started phone server.
class PhoneServer {
  /// The server on [port], opened with [token]. [remote] lends its settings
  /// to the listens; nothing is sent through it.
  new({
    required int port,
    required String token,
    required RtdbClient remote,
    required http.Client web,
    required String dev,
    required UlidGenerator ulid,
  }) : base = Uri.parse('http://127.0.0.1:$port') {
    _web = BearerClient(web, base, token);
    final client = PhoneMirrorClient(base, remote: remote, httpClient: _web);
    stream = RtdbStream(client);
    relay = RequestRelay(
      client: client,
      stream: stream,
      dev: dev,
      ulid: ulid,
      local: base,
      localClient: _web,
    );
  }

  /// How long a small call may take (the server starts cold in proot).
  static const callTimeout = Duration(seconds: 20);

  /// The server's origin.
  final Uri base;
  late final BearerClient _web;

  /// Its `live`, `sessions/{sid}` and `requests`.
  late final RtdbStream stream;

  /// Requests answered on the phone.
  late final RequestRelay relay;

  /// Hands [login] over (kept there in memory only).
  Future<void> login(PhoneLogin login) =>
      _call('POST', '/api/phone/login', login.toJson());

  /// What it has open and what the PC still lacks.
  Future<PhoneServerStatus> status() async =>
      PhoneServerStatus.fromJson(await _call('GET', '/api/phone/status'));

  /// Sends its work on and lets go of the open session.
  Future<Handover> handover() async {
    final j = await _call('POST', '/api/phone/handover', const {});
    final session = j['session'];
    return (
      session: session is String ? session : null,
      synced: j['synced'] == true,
    );
  }

  Future<Json> _call(String method, String route, [Json? body]) async {
    final http.Response res;
    try {
      final url = base.resolve(route);
      res =
          await (method == 'GET'
                  ? _web.get(url)
                  : _web.post(
                      url,
                      headers: const {'content-type': 'application/json'},
                      body: jsonEncode(body),
                    ))
              .timeout(callTimeout);
    } on Exception {
      // Not rethrown: the text of an http error may quote the request.
      throw PhoneServerException(route);
    }
    if (res.statusCode < 200 || res.statusCode > 299) {
      throw PhoneServerException(route, res.statusCode);
    }
    try {
      final j = res.body.isEmpty ? null : jsonDecode(res.body);
      return j is Json ? j : const {};
    } on FormatException {
      return const {};
    }
  }
}
