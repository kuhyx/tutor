/// One call to a model server that speaks JSON.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/store.dart';

/// The server answered with an error.
class HttpRefusal implements IOException {
  /// With the [status] of the answer.
  const new(this.status);

  /// As 404.
  final int status;

  @override
  String toString() => 'HTTP $status';
}

Future<HttpClientResponse> _call(HttpClient client, String url, Json? body) {
  final target = Uri.parse(url);
  if (body == null) return client.getUrl(target).then((ask) => ask.close());
  return client.postUrl(target).then((ask) {
    ask.headers.contentType = ContentType.json;
    ask.add(utf8.encode(jsonEncode(body)));
    return ask.close();
  });
}

/// The status of a GET of [url], within [limit].
Future<int> httpStatus(String url, {required Duration limit}) async {
  final client = HttpClient()..connectionTimeout = limit;
  try {
    return (await _call(client, url, null).timeout(limit)).statusCode;
  } finally {
    client.close(force: true);
  }
}

/// What [url] answers, decoded: a POST of [body], or a GET without one.
///
/// It throws an [IOException], a [TimeoutException] when a part takes longer
/// than [limit], or a [FormatException].
Future<Object?> jsonCall(
  String url, {
  required Duration limit,
  Json? body,
}) async {
  final client = HttpClient()..connectionTimeout = limit;
  try {
    final answer = await _call(client, url, body).timeout(limit);
    if (answer.statusCode >= 300) throw HttpRefusal(answer.statusCode);
    final bytes = await answer.timeout(limit).expand((part) => part).toList();
    return jsonDecode(utf8.decode(bytes));
  } finally {
    client.close(force: true);
  }
}
