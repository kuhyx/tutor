/// The answers of the local server.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

const _types = {
  'html': 'text/html; charset=utf-8',
  'js': 'text/javascript; charset=utf-8',
  'mjs': 'text/javascript; charset=utf-8',
  'css': 'text/css; charset=utf-8',
  'txt': 'text/plain; charset=utf-8',
  'json': 'application/json',
  'map': 'application/json',
  'wasm': 'application/wasm',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'svg': 'image/svg+xml',
  'ico': 'image/vnd.microsoft.icon',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'woff2': 'font/woff2',
};

/// The short answers.
extension HttpAnswer on HttpRequest {
  /// Ends with [status] and [text].
  Future<void> answer(int status, [String text = '']) async {
    response.statusCode = status;
    if (text.isEmpty) {
      response.headers.removeAll('content-type'); // one is there by default
    } else {
      response.headers.set('content-type', 'text/plain; charset=utf-8');
      response.add(utf8.encode(text));
    }
    await response.close();
  }

  /// Ends with [status] and [body]; the browser keeps no copy if [isSecret].
  Future<void> answerJson(
    Object? body, {
    int status = HttpStatus.ok,
    bool isSecret = false,
  }) async {
    response
      ..statusCode = status
      ..headers.set('content-type', 'application/json');
    if (isSecret) response.headers.set('cache-control', 'no-store');
    response.add(utf8.encode(jsonEncode(body)));
    await response.close();
  }

  /// Sends the browser to [place].
  Future<void> sendTo(String place, {int status = 307}) async {
    response.headers.set('location', place);
    await answer(status);
  }

  /// Ends with [file], or with 304 if the browser has it already.
  Future<void> answerFile(File file, {bool mustAskAgain = false}) async {
    final stat = file.statSync();
    final changed = stat.modified.microsecondsSinceEpoch.toRadixString(16);
    final tag = '"$changed-${stat.size.toRadixString(16)}"';
    response.headers.set('etag', tag);
    if (mustAskAgain) response.headers.set('cache-control', 'no-cache');
    if (isKnown(tag)) return await answer(HttpStatus.notModified);
    final name = file.path.split('/').last;
    response.headers
      ..set(
        'content-type',
        _types[name.split('.').last] ?? 'application/octet-stream',
      )
      ..contentLength = stat.size;
    await response.addStream(file.openRead());
    await response.close();
  }

  /// Whether the browser has the answer with [tag] already.
  bool isKnown(String tag) => (headers.value('if-none-match') ?? '')
      .split(',')
      .any((one) => pythonStrip(one).replaceFirst('W/', '') == tag);

  /// The object in the body; an empty one if there is none, which [warn] gets.
  Future<Json> readObject(void Function(String) warn) async {
    try {
      final body = pythonJsonDecodeBytes(
        await fold(<int>[], (all, part) => all..addAll(part)),
      );
      return body is Json ? body : {};
    } on FormatException catch (error) {
      warn('${uri.path} body is not JSON: ${error.message}');
      return {};
    }
  }
}
