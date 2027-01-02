/// Keeps each other web page out of the server.
///
/// It listens on loopback, but any page in the browser can still reach it: a
/// plain POST from another site needs no permission, and DNS can point a
/// hostile name at 127.0.0.1. `/api/start` runs Claude with all its tools.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show pythonLower;

const _safe = {'GET', 'HEAD', 'OPTIONS'};

/// The `Host` values that the page itself sends for [port].
Set<String> localHosts(int port) => {
  for (final name in const ['127.0.0.1', 'localhost', '[::1]']) '$name:$port',
};

/// Why a request is refused, as its status and text; null lets it through.
(int, String)? refusalOf({
  required int port,
  required String method,
  String? host,
  String? contentType,
  String? origin,
  bool isSocket = false,
}) {
  final asked = pythonLower(host ?? '');
  if (!localHosts(port).contains(asked)) return (403, 'forbidden host');
  if (isSocket || _safe.contains(method)) return null;
  // Another site cannot send this type unless we allow it, and we never do.
  final type = pythonLower(pythonStrip((contentType ?? '').split(';').first));
  if (type != 'application/json') return (415, 'application/json required');
  return origin == null || pythonLower(origin) == 'http://$asked'
      ? null
      : (403, 'forbidden origin');
}
