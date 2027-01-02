/// The Flutter page at `/app/`, and the two routes that sign it in once.
///
/// The desktop app is this page in a window of Chrome. Nothing outside the
/// profile of Chrome can write its storage, so the page gets the Firebase
/// session of this PC and the passphrase of the synced apps from here. Each is
/// given only once per start of the server and only to the page itself. Each
/// refusal is the same 404, so that a probe does not learn the reason.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/relay/connection.dart' show passphraseFileOf;
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/web/http_answer.dart';

const _fields = ['id_token', 'refresh_token', 'expires_at'];
const _localNames = {'127.0.0.1', 'localhost', '[::1]'};
const _notBuilt =
    'The Tutor web app is not built. Run: cd app && fvm flutter pub get && '
    'fvm flutter build web --release --no-pub --no-wasm-dry-run '
    '--base-href /app/';

/// Serves the page and the two secrets.
class WebApp {
  /// The build in [folder]; [warn] gets what goes to the log.
  new({
    required this.folder,
    required this.session,
    required this.passphrase,
    required this.warn,
  });

  /// The one in use; `TUTOR_WEBAPP_DIR`, `TUTOR_FIREBASE_AUTH` and
  /// `TUTOR_CRDT_PASSWORD` move its files. The build is in the release
  /// [repo] if nothing says another place.
  factory ofUser({
    required Directory repo,
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    String said(String name) => env[name] ?? '';
    final folder = said('TUTOR_WEBAPP_DIR');
    final session = said('TUTOR_FIREBASE_AUTH');
    final passphrase = said('TUTOR_CRDT_PASSWORD');
    return WebApp(
      folder: Directory(folder.isEmpty ? '${repo.path}/app/build/web' : folder),
      session: File(
        session.isEmpty
            ? '${env['HOME']}/.config/tutor/firebase_auth.json'
            : session,
      ),
      passphrase: passphrase.isEmpty ? passphraseFileOf(env) : File(passphrase),
      warn: warn,
    );
  }

  /// The build of the page.
  final Directory folder;

  /// The Firebase session of this PC.
  final File session;

  /// The passphrase of the synced apps.
  final File passphrase;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  final Set<String> _given = {};

  /// Answers a GET of [request] below `/app`; whether it is one.
  Future<bool> take(HttpRequest request) async {
    final path = request.uri.path;
    switch (path) {
      case '/app':
        await request.sendTo('/app/', status: 308);
      case '/app/sync-credentials':
        await _giveOnce(request, _readSession);
      case '/app/sync-passphrase':
        await _giveOnce(request, _readPassphrase);
      case _ when path.startsWith('/app/'):
        await _file(request);
      default:
        return false;
    }
    return true;
  }

  Json? _readSession() {
    final Object? data;
    try {
      data = pythonJsonDecodeBytes(session.readAsBytesSync());
    } on FormatException catch (error) {
      warn('no usable seeded session at ${session.path}: ${error.message}');
      return null;
    } on FileSystemException catch (error) {
      warn('no usable seeded session at ${session.path}: $error');
      return null;
    }
    final found = {
      if (data is Json)
        for (final name in _fields)
          if (data[name] case final String said) name: said,
    };
    if (found.length == _fields.length) return found;
    warn('seeded session at ${session.path} lacks ${_fields.join(', ')}');
    return null;
  }

  Json? _readPassphrase() {
    if (!passphrase.existsSync()) return null;
    try {
      final secret = pythonStrip(passphrase.readAsStringSync());
      return secret.isEmpty ? null : {'passphrase': secret};
    } on FileSystemException catch (error) {
      warn('cannot read ${passphrase.path} ($error): e2e stays locked');
      return null;
    }
  }

  Future<void> _giveOnce(HttpRequest request, Json? Function() read) async {
    final path = request.uri.path;
    // A refused request does not use up the one time.
    final body = _given.contains(path) || !_isPage(request) ? null : read();
    if (body == null) return await request.answer(HttpStatus.notFound);
    _given.add(path);
    await request.answerJson(body, isSecret: true);
  }

  static bool _isPage(HttpRequest request) {
    final host = request.headers.value('host') ?? '';
    final site = request.headers.value('sec-fetch-site') ?? 'same-origin';
    return _localNames.contains(host.replaceFirst(RegExp(r':[^:\]]*$'), '')) &&
        const {'same-origin', 'none'}.contains(site);
  }

  /// A file of the build. The browser asks each time if it is still the same:
  /// an old start page must never meet a new program.
  Future<void> _file(HttpRequest request) async {
    if (!File('${folder.path}/index.html').existsSync()) {
      return await request.answer(HttpStatus.serviceUnavailable, _notBuilt);
    }
    final List<String> parts;
    try {
      parts = request.uri.pathSegments.skip(1).toList();
    } on FormatException catch (error) {
      warn('a path that is no text: ${error.message}');
      return await request.answer(HttpStatus.notFound, 'Not Found');
    }
    if (parts.last.isEmpty) parts.last = 'index.html';
    final isOutside = parts.any(
      (part) => part == '..' || part.contains('/') || part.contains('\u0000'),
    );
    final file = File('${folder.path}/${parts.join('/')}');
    if (isOutside || !file.existsSync()) {
      return await request.answer(HttpStatus.notFound, 'Not Found');
    }
    await request.answerFile(file, mustAskAgain: true);
  }
}
