/// One GET from the web.
library;

import 'dart:async';
import 'dart:io';

/// The longest wait for a connection, for the head of an answer, and for each
/// part of its body.
const _limit = Duration(seconds: 20);

/// Gets the body of an address.
typedef Fetch = Future<List<int>> Function(String url);

/// The body of [url]. Each way to fail throws an [IOException].
///
/// The caller checks the host: this takes any address.
Future<List<int>> webGet(String url, {required String agent}) async {
  final client = HttpClient()
    ..connectionTimeout = _limit
    ..userAgent = agent;
  try {
    final request = await client.getUrl(Uri.parse(url));
    final answer = await request.close().timeout(_limit);
    if (answer.statusCode >= 400) {
      throw HttpException(
        'HTTP Error ${answer.statusCode}: ${answer.reasonPhrase}',
      );
    }
    return await answer.timeout(_limit).expand((part) => part).toList();
  } on TimeoutException {
    throw HttpException('no answer in ${_limit.inSeconds} s');
  } finally {
    client.close(force: true);
  }
}
