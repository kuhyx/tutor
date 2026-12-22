/// The browser build's database: the RTDB tree the app already speaks, kept
/// in memory, saved in the browser and streamed back to the app. It stands
/// where the real database and the PC stand in the normal app.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/sync/rtdb_stream.dart';

/// Answers one request (its kind and body) with its `result` node.
typedef SiteWorker = Future<Json> Function(String kind, Json body);

const _key = 'site/db';

/// The tree, its REST face ([client]) and its listen face ([stream]).
class SiteDb {
  SiteDb._(this.kv, this.root);

  /// Loads the saved tree, or starts from [seed].
  static Future<SiteDb> open(KvStore kv, Json Function() seed) async {
    final saved = await kv.get(_key);
    return SiteDb._(kv, saved == null ? seed() : jsonDecode(saved));
  }

  /// Where the tree is saved.
  final KvStore kv;

  /// The whole tree.
  Object? root;

  /// Answers requests written under `requests/`.
  SiteWorker? worker;

  final _changes = StreamController<void>.broadcast();
  final _answered = <String>{};
  Future<void> _queue = Future.value();
  Future<void> _saving = Future.value();

  /// The REST client the app reads and writes through.
  late final RtdbClient client = RtdbClient(
    databaseUrl: 'https://site',
    idToken: () async => 'site',
    httpClient: MockClient(_handle),
    namespace: '',
  );

  /// The listen side.
  late final RtdbStream stream = _SiteStream(this);

  /// The node at [path].
  Object? read(String path) => getAt(root, path);

  /// Writes [value] at [path], saves and tells the listeners.
  void write(String path, Object? value) {
    root = setAt(root, path, _resolve(value));
    _changed();
  }

  void _changed() {
    final snapshot = jsonEncode(root);
    _saving = _saving.then((_) => kv.set(_key, snapshot));
    _changes.add(null);
  }

  /// Completes once queued requests are answered and the tree is saved.
  Future<void> settled() async {
    await _queue;
    await _saving;
  }

  Object? _resolve(Object? v) {
    if (v is! Map<String, dynamic>) return v;
    if (v.length == 1 && v['.sv'] == 'timestamp') {
      return DateTime.now().millisecondsSinceEpoch;
    }
    return {for (final e in v.entries) e.key: _resolve(e.value)};
  }

  Future<http.Response> _handle(http.Request req) async {
    final path = req.url.path.replaceFirst(RegExp(r'\.json$'), '');
    final q = req.url.queryParameters;
    switch (req.method) {
      case 'GET':
        var value = read(path);
        if (q['shallow'] == 'true' && value is Map<String, dynamic>) {
          value = {for (final k in value.keys) k: true};
        }
        final start = q['startAt'];
        if (start != null && value is Map<String, dynamic>) {
          final from = jsonDecode(start) as String;
          final kept = {
            for (final e in value.entries)
              if (e.key.compareTo(from) >= 0) e.key: e.value,
          };
          value = kept.isEmpty ? null : kept;
        }
        return _json(value);
      case 'PUT':
        write(path, jsonDecode(req.body));
      case 'PATCH':
        final patch = jsonDecode(req.body) as Map<String, dynamic>;
        for (final e in patch.entries) {
          root = setAt(root, '$path/${e.key}', _resolve(e.value));
        }
        _changed();
      default:
        write(path, null);
    }
    _answerRequests();
    return _json(read(path));
  }

  http.Response _json(Object? v) => http.Response.bytes(
    utf8.encode(jsonEncode(v)),
    200,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  void _answerRequests() {
    final all = read(Paths.requests);
    final worker = this.worker;
    if (all is! Map<String, dynamic> || worker == null) return;
    for (final MapEntry(key: rid, value: node) in all.entries) {
      if (node is! Map<String, dynamic> || node['result'] != null) continue;
      final req = node['req'];
      if (req is! Map<String, dynamic> || !_answered.add(rid)) continue;
      final body = req['body'];
      _queue = _queue.then((_) async {
        // After the sender's write returned, as with a real PC.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        Json result;
        try {
          result = await worker(
            '${req['kind']}',
            body is Map<String, dynamic> ? body : const {},
          );
        } on Object {
          result = {'ok': false, 'code': 'worker_error'};
        }
        write('${Paths.requests}/$rid/result', result);
      });
    }
  }
}

class _SiteStream implements RtdbStream {
  new(this.db);

  final SiteDb db;

  @override
  RtdbClient get client => db.client;

  @override
  Stream<RtdbEvent> listen(
    String path, {
    Map<String, String> query = const {},
  }) {
    late final StreamController<RtdbEvent> out;
    StreamSubscription<void>? sub;
    String? last;
    void emit() {
      final value = db.read(path);
      final now = jsonEncode(value);
      if (now == last) return;
      last = now;
      out.add(RtdbPut('/', value));
    }

    out = StreamController<RtdbEvent>(
      onListen: () {
        out.add(const RtdbConnected());
        emit();
        sub = db._changes.stream.listen((_) => emit());
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }
}
