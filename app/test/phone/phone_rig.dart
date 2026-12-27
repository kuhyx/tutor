/// The PC (a queue behind REST, listens pushed by hand) and the phone's
/// server, both behind one fake HTTP client.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_relay.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/phone/phone_sessions.dart';
import 'package:tutor/phone/phone_stream.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/util/ulid.dart';

import '../support/fake_stream.dart';

/// The device.
const dev = '0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10';

/// The session the phone opens.
const phoneSid = '20261012-180000-aaaa';

/// The session the PC had.
const pcSid = '20261012-170448-5b71';

/// The id token handed over (a secret).
const idToken = 'SECRET.eyJleHAiOjQwMDAwMDAwMDB9.TOKEN';

/// A [FakeStream] whose client is real.
class PcStream extends FakeStream {
  new(this._client);

  final RtdbClient Function() _client;

  @override
  RtdbClient get client => _client();
}

/// A fake claude-phone that can be held back, and counts.
class GateClaude extends FakePhoneClaude {
  /// When set, [backend] waits for it.
  Completer<void>? gate;

  /// How often a backend was asked for.
  int asked = 0;

  @override
  Future<PhoneBackend> backend(String name) async {
    asked++;
    await gate?.future;
    return await super.backend(name);
  }
}

/// A [MemoryKv] that can fail to read.
class BreakingKv extends MemoryKv {
  /// While true, [get] throws.
  bool broken = false;

  @override
  Future<String?> get(String key) async {
    if (broken) throw StateError('kv');
    return await super.get(key);
  }
}

/// Everything around one [PhoneRelay].
class Rig {
  new({
    Duration patience = const Duration(minutes: 1),
    Duration pulseEvery = const Duration(seconds: 30),
    Duration keepEvery = const Duration(minutes: 10),
  }) {
    final web = MockClient.streaming(_serve);
    sends = SendWatch(web);
    pc = RtdbClient(
      databaseUrl: 'https://db',
      idToken: () async => idToken,
      httpClient: sends,
      retryWaits: const [Duration.zero, Duration.zero],
    );
    pcStream = PcStream(() => pc);
    var now = 1791731346000;
    final ulid = UlidGenerator(now: () => now++);
    mode = PhoneMode(
      kv: kv,
      claude: claude,
      pulseEvery: pulseEvery,
      keepEvery: keepEvery,
      login: () async => PhoneLogin(
        databaseUrl: 'https://db',
        idToken: token,
        key: const [1, 2, 3],
      ),
      serve: (backend) => PhoneServer(
        port: backend.port,
        token: backend.token,
        remote: pc,
        web: web,
        dev: dev,
        ulid: ulid,
      ),
    );
    sessions = PhoneSessions(kv);
    stream = PhoneStream(pcStream, mode, sessions);
    relay = PhoneRelay(
      client: pc,
      stream: pcStream,
      dev: dev,
      ulid: ulid,
      mode: mode,
      sessions: sessions,
      sends: sends,
      patience: patience,
      retryBack: const Duration(milliseconds: 20),
    );
  }

  final kv = BreakingKv();

  /// The id token the app has.
  String token = idToken;
  final claude = GateClaude();
  late final SendWatch sends;
  late final RtdbClient pc;
  late final PcStream pcStream;
  late final PhoneMode mode;
  late final PhoneSessions sessions;
  late final PhoneStream stream;
  late final PhoneRelay relay;

  /// What fails a PC call, by method; null serves it.
  String? Function(String method) pcFails = (_) => null;

  /// The PC's queue: `requests/{rid}`.
  final Map<String, Json> queue = {};

  /// Every request that reached the PC's database: `METHOD path`.
  final List<String> pcCalls = [];

  /// Claims the node between the phone's read and its delete.
  bool claimBeforeDelete = false;

  /// Every request to the phone server.
  final List<http.BaseRequest> phoneCalls = [];

  /// The bodies the phone server was sent, by route.
  final List<(String, Json)> phoneBodies = [];

  /// The requests the phone server took.
  List<Json> get phoneRequests => [
    for (final (route, body) in phoneBodies)
      if (route.startsWith('/api/relay/')) body,
  ];

  /// How the phone ends a request of [String] kind.
  Json Function(Json req) phoneAnswer = (req) => {
    'ok': true,
    'at': 1,
    'data': {'session': phoneSid},
  };

  /// A removal lands, but its answer does not arrive.
  bool loseDeleteAnswer = false;

  /// Answers one route with this status, every time.
  final Map<String, int> phoneStatus = {};

  /// Routes whose connection the phone server drops.
  final Set<String> phoneDrops = {};

  /// Sent in place of JSON by `status`.
  String? statusBody;

  /// While set, a handover waits for it.
  Completer<void>? holdHandover;

  /// While set, a PC DELETE waits for it.
  Completer<void>? holdDelete;

  /// The phone takes requests and never ends them.
  bool phoneSilent = false;

  /// How many requests the phone server refuses next.
  int phoneRefuses = 0;

  /// The rids of the requests sent to the phone, oldest first.
  List<String> get phoneRids => [
    for (final (route, _) in phoneBodies)
      if (route.startsWith('/api/relay/')) route.split('/').last,
  ];

  /// What `handover` answers.
  int handoverStatus = 200;

  /// What the PC still lacks.
  int pending = 0;

  /// Answers `status` with this, once.
  int? statusFailsOnce;

  final Map<String, Json> _done = {};
  final List<StreamController<List<int>>> _listens = [];

  /// Requests named by the PC's queue, oldest first.
  List<Json> get pcRequests => [
    for (final node in queue.values) node['req'] as Json,
  ];

  /// The worker beats: the PC is online.
  Future<void> pcBeats() async {
    pcStream
      ..emit(Paths.workers, const RtdbPut('/', {'w': 1}))
      ..emit(Paths.workers, const RtdbPut('/', {'w': 2}));
    await pause();
  }

  /// No worker: the PC is offline.
  Future<void> pcGone() async {
    pcStream.emit(Paths.workers, const RtdbPut('/', null));
    await pause();
  }

  /// The PC ends [rid] well, with [data].
  void pcEnds(String rid, [Json data = const {}]) => pcStream.emit(
    Paths.request(rid),
    RtdbPut('/', {
      ...?queue[rid],
      'result': {'ok': true, 'at': 1, 'data': data},
    }),
  );

  /// The PC refuses [rid] with [code].
  void pcEndsBadly(String rid, String code) => pcStream.emit(
    Paths.request(rid),
    RtdbPut('/', {
      ...?queue[rid],
      'result': {'ok': false, 'at': 1, 'code': code},
    }),
  );

  Future<http.StreamedResponse> _serve(
    http.BaseRequest request,
    http.ByteStream body,
  ) async {
    final text = await body.bytesToString();
    if (request.method == 'DELETE') await holdDelete?.future;
    if (request.url.path == '/api/phone/handover') await holdHandover?.future;
    return request.url.host == 'db'
        ? _db(request, text)
        : _phone(request, text);
  }

  http.StreamedResponse _json(
    Object? value, {
    int status = 200,
    Map<String, String> headers = const {},
  }) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(value))),
    status,
    headers: headers,
  );

  http.StreamedResponse _db(http.BaseRequest request, String text) {
    final method = request.method;
    final path = request.url.path;
    pcCalls.add('$method $path');
    final failure = pcFails(method);
    if (failure != null) throw http.ClientException(failure, request.url);
    final rid = RegExp('requests/([0-9A-Z]+)').firstMatch(path)?.group(1);
    if (rid == null) return _json(null);
    if (method == 'PUT') {
      queue[rid] = {'req': jsonDecode(text)};
      return _json(queue[rid]);
    }
    if (method == 'GET') {
      final node = queue[rid];
      final answer = _json(node, headers: {'etag': '${node?.length}'});
      if (claimBeforeDelete) node?['claim'] = {'phase': 'thinking'};
      return answer;
    }
    if (method == 'DELETE') {
      if (request.headers['if-match'] != '${queue[rid]?.length}') {
        return _json(queue[rid], status: 412, headers: {'etag': 'x'});
      }
      queue.remove(rid);
      if (loseDeleteAnswer) {
        throw http.ClientException('Connection reset', request.url);
      }
    }
    return _json(null);
  }

  http.StreamedResponse _phone(http.BaseRequest request, String text) {
    phoneCalls.add(request);
    final path = request.url.path;
    if (path.startsWith('/api/mirror/')) return _listen(path);
    final body = text.isEmpty ? const <String, dynamic>{} : jsonDecode(text);
    phoneBodies.add((path, body as Json));
    if (phoneDrops.contains(path)) {
      throw http.ClientException('Connection reset', request.url);
    }
    final fixed = phoneStatus[path];
    if (fixed != null) return _json(null, status: fixed);
    final raw = statusBody;
    if (path == '/api/phone/status' && raw != null) {
      return http.StreamedResponse(Stream.value(utf8.encode(raw)), 200);
    }
    if (path == '/api/phone/status') {
      final failed = statusFailsOnce;
      statusFailsOnce = null;
      if (failed != null) return _json(null, status: failed);
      return _json({
        'pending': {'sessions': pending},
      });
    }
    if (path == '/api/phone/handover') {
      return _json({
        'session': phoneSid,
        'synced': pending == 0,
      }, status: handoverStatus);
    }
    if (path.startsWith('/api/relay/')) {
      final rid = path.split('/').last;
      if (phoneRefuses > 0) {
        phoneRefuses--;
        return _json(null, status: 500);
      }
      if (phoneSilent) return _json(null, status: 202);
      _done[rid] = {'req': body, 'result': phoneAnswer(body)};
      for (final listen in _listens) {
        _push(listen, '/$rid', _done[rid]);
      }
      return _json(null, status: 202);
    }
    return _json(null);
  }

  http.StreamedResponse _listen(String path) {
    final out = StreamController<List<int>>();
    if (path.endsWith('/requests.json')) {
      _listens.add(out);
      _push(out, '/', _done);
    } else {
      _push(out, '/', null);
    }
    return http.StreamedResponse(
      out.stream,
      200,
      headers: const {'content-type': 'text/event-stream'},
    );
  }

  void _push(StreamController<List<int>> out, String path, Object? data) =>
      out.add(
        utf8.encode(
          'event: put\ndata: ${jsonEncode({'path': path, 'data': data})}\n\n',
        ),
      );
}

/// Lets the fakes run.
Future<void> pause([int ms = 10]) =>
    Future<void>.delayed(Duration(milliseconds: ms));
