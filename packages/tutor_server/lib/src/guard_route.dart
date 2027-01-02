/// What leetcode-guard says about the theory of today, from its local page.
/// Only to show it.
///
/// The publisher waits for the answer, so a guard that is away, slow or broken
/// costs it half a second at most, and then nothing for a while.
library;

import 'dart:async';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

const _usual = 'http://127.0.0.1:8771/api/theory';
const _limit = Duration(milliseconds: 500); // for all of it
const _afterFailure = Duration(seconds: 30);
const _afterAnswer = Duration(seconds: 5);
const _maxBody = 4096;

/// The page of the guard.
class GuardRoute {
  /// At [url]; [elapsed] is a clock that only goes ahead.
  new(this.url, {required this.warn, Duration Function()? elapsed})
    : _elapsed = elapsed ?? _watch();

  /// The one in use; `TUTOR_GUARD_THEORY_URL` moves it for a test.
  factory ofUser({
    required void Function(String) warn,
    Map<String, String>? environment,
  }) {
    final said =
        (environment ?? Platform.environment)['TUTOR_GUARD_THEORY_URL'] ?? '';
    return GuardRoute(said.isEmpty ? _usual : said, warn: warn);
  }

  /// The address.
  final String url;

  /// Gets a line when the page goes away and when it is back.
  final void Function(String) warn;

  final Duration Function() _elapsed;
  bool? _isThere;
  Duration _askAgain = Duration.zero;
  Json? _known;
  Future<Json?>? _asking;

  /// Its `theory`; null when it gave none.
  Future<Json?> theory() {
    if (_elapsed() < _askAgain) return Future.syncValue(_known);
    return _asking ??= _ask().whenComplete(() => _asking = null);
  }

  Future<Json?> _ask() async {
    _known = null;
    final Object? body;
    try {
      body = await _get();
    } on Exception catch (error) {
      _askAgain = _elapsed() + _afterFailure;
      _note('unreachable, bar blank: $error', isThere: false);
      return null;
    }
    if (body case {'theory': final Json theory}) {
      _askAgain = _elapsed() + _afterAnswer;
      _note('reachable again', isThere: true);
      return _known = theory;
    }
    _note('gave no theory map, bar blank', isThere: false);
    return null;
  }

  /// One line for each change; that it works at first is no news.
  void _note(String line, {required bool isThere}) {
    final isNews = isThere ? _isThere == false : _isThere != false;
    _isThere = isThere;
    if (isNews) warn('guard theory route $line');
  }

  Future<Object?> _get() async {
    final at = Uri.parse(url);
    if (!at.isScheme('http')) throw FormatException('not an http URL', url);
    final client = HttpClient();
    try {
      return pythonJsonDecodeBytes(await _body(client, at).timeout(_limit));
    } finally {
      client.close(force: true);
    }
  }

  Future<List<int>> _body(HttpClient client, Uri at) async {
    final answer = await (await client.getUrl(at)).close();
    if (answer.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${answer.statusCode}');
    }
    final body = <int>[];
    await for (final part in answer) {
      body.addAll(part);
      if (body.length > _maxBody) {
        throw const HttpException('answer over $_maxBody bytes');
      }
    }
    return body;
  }
}

/// A clock that starts now.
Duration Function() _watch() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}
