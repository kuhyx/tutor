/// The server of the tutor on 127.0.0.1, which no other PC can reach.
///
/// The page talks to the engine as the phone does, over the relay
/// (`LocalPage`). The other routes are for the scripts: start, message, stop
/// and state.
library;

import 'dart:async';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/engine.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/local_guard.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/relay/local_page.dart';
import 'package:tutor_server/src/signed_state.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/web/http_answer.dart';
import 'package:tutor_server/src/web/web_app.dart';

/// The port in use.
const defaultPort = 8778;

const _messageIdLength = 64;
final _mediaName = RegExp(r'^[0-9a-f]{16}(-\d)?\.(png|jpg|svg)$');
const _signedState = '/api/signed-state';

/// Serves the page, the pictures and the routes of the scripts.
class LocalServer {
  /// For [engine] and [web]; [page] is null if the relay does not run. [warn]
  /// gets what goes to the log.
  new({
    required this.engine,
    required this.web,
    required this.images,
    required this.diagrams,
    required this.signed,
    required this.warn,
    this.page,
  });

  /// Has the lesson.
  final Engine engine;

  /// The page.
  final WebApp web;

  /// Where the photos are.
  final Directory images;

  /// Where the drawings are.
  final Directory diagrams;

  /// What the locks of the other PC read.
  final SignedState signed;

  /// The relay for the page.
  final LocalPage? page;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  late final HttpServer _server;

  /// The port that it listens on.
  int get port => _server.port;

  /// Listens on [port]; 0 takes a free one.
  Future<void> start({int port = defaultPort}) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server.listen(
      (request) => unawaited(_serve(request)),
      onError: (Object error) => warn('a broken connection: $error'),
    );
  }

  /// Ends each connection, also one that listens.
  Future<void> stop() => _server.close(force: true);

  Future<void> _serve(HttpRequest request) async {
    try {
      final headers = request.headers;
      final refused = refusalOf(
        port: port,
        method: request.method,
        host: headers.value('host'),
        contentType: headers.value('content-type'),
        origin: headers.value('origin'),
      );
      if (refused case (final status, final why)) {
        return await request.answer(status, why);
      }
      await _route(request);
    } on IOException catch (error) {
      warn('${request.uri.path} was left: $error');
    } on Object catch (error, trace) {
      warn('unhandled tutor error: $error\n$trace');
      await _fail(request, HttpStatus.internalServerError, error, trace);
    }
  }

  Future<void> _fail(
    HttpRequest request,
    int status,
    Object error,
    StackTrace trace, [
    Json more = const {},
  ]) async {
    try {
      // Only he can read it, so it may say where the error is.
      await request.answerJson({
        'error': '$error',
        'type': '${error.runtimeType}',
        'traceback': '$trace',
        ...more,
      }, status: status);
    } on Object catch (late) {
      warn('${request.uri.path} got no second answer: $late');
    }
  }

  Future<void> _route(HttpRequest request) async {
    if (await page?.take(request) ?? false) return;
    final path = request.uri.path;
    final isRead = request.method == 'GET' || request.method == 'HEAD';
    final post = switch (path) {
      '/api/start' => _start,
      '/api/message' => _message,
      '/api/stop' => _stop,
      _ => null,
    };
    if (post != null) {
      return request.method == 'POST'
          ? await post(request)
          : await request.answer(HttpStatus.methodNotAllowed);
    }
    if (isRead) {
      if (path == '/') return await request.sendTo('/app/');
      if (path == '/api/state') return await request.answerJson(engine.state());
      if (path == _signedState) return await _signedRows(request);
      if (path.startsWith('/media/')) return await _media(request);
      if (await web.take(request)) return;
    }
    await request.answer(HttpStatus.notFound, 'Not Found');
  }

  Future<void> _media(HttpRequest request) async {
    final name = request.uri.path.substring('/media/'.length);
    final folder = name.endsWith('.svg') ? diagrams : images;
    final file = File('${folder.path}/$name');
    return _mediaName.hasMatch(name) && file.existsSync()
        ? await request.answerFile(file)
        : await request.answer(HttpStatus.notFound);
  }

  Future<void> _signedRows(HttpRequest request) async {
    final since = request.uri.queryParameters['since'] ?? '';
    final tag = signed.stamp(since);
    try {
      final isKnown = request.isKnown(tag);
      final state = isKnown ? null : signed.export(since: since);
      request.response.headers.set('etag', tag);
      if (isKnown) return await request.answer(HttpStatus.notModified);
      await request.answerJson(state);
    } on LedgerError catch (error) {
      warn('signed state not sent: $error');
      await request.answerJson({
        'error': '$error',
      }, status: HttpStatus.serviceUnavailable);
    }
  }

  /// The `device` of [body]; null if it is none, which is answered here.
  Future<Device?> _deviceOf(HttpRequest request, Json body) async {
    try {
      return Device.of(body['device']);
    } on FormatException catch (error) {
      await _refuse(request, error.message);
    }
    return null;
  }

  Future<void> _refuse(HttpRequest request, String why) {
    warn('request refused: $why');
    return request.answerJson({'error': why}, status: HttpStatus.badRequest);
  }

  Future<void> _start(HttpRequest request) async {
    final body = await request.readObject(warn);
    final device = await _deviceOf(request, body);
    if (device == null) return;
    final card = body['card_id'];
    await _say(
      request,
      () => engine.start(
        card: card == null ? null : pythonStrOf(card),
        device: device,
      ),
    );
  }

  Future<void> _message(HttpRequest request) async {
    final body = await request.readObject(warn);
    final text = pythonStrip(pythonStrOf(body['text'] ?? ''));
    if (text.isEmpty) return await _refuse(request, 'empty message');
    final device = await _deviceOf(request, body);
    if (device == null) return;
    final id = pythonStrOf(body['msg_id'] ?? '');
    await _say(
      request,
      () => engine.reply(
        text,
        ahead: pythonFloatOf(body['advance_s'] ?? 0) ?? 0,
        messageId: id.length > _messageIdLength
            ? id.substring(0, _messageIdLength)
            : id,
        via: Delivery(
          sentAt: switch (body['sent_at']) {
            final num at => at.toDouble(),
            _ => null,
          },
          device: device,
        ),
      ),
    );
  }

  Future<void> _stop(HttpRequest request) => _say(request, engine.stop);

  Future<void> _say(HttpRequest request, Future<Json> Function() act) async {
    final Json said;
    try {
      said = await act();
    } on ClaudeUnavailable catch (error, trace) {
      warn('Claude unavailable: $error');
      return await _fail(request, HttpStatus.serviceUnavailable, error, trace, {
        'code': 'claude_unavailable',
        ...error.fields,
      });
    } on Exception catch (error, trace) {
      warn('tutor call failed: $error');
      return await _fail(request, HttpStatus.badGateway, error, trace);
    }
    await request.answerJson(said);
  }
}
