/// Python's `quote` and `unquote` for web addresses.
library;

import 'dart:convert';

final _plain = RegExp('[A-Za-z0-9_.~-]');
final _escapes = RegExp('(?:%[0-9A-Fa-f]{2})+');

/// [text] with a `%` form for each byte but letters, digits, `_.~-` and the
/// signs in [safe].
String urlQuote(String text, {String safe = '/'}) => [
  for (final byte in utf8.encode(text))
    if (String.fromCharCode(byte) case final sign
        when byte < 128 && (_plain.hasMatch(sign) || safe.contains(sign)))
      sign
    else
      '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
].join();

/// [values] as the query of an address, a space as `+`.
String urlQuery(Map<String, Object> values) => [
  for (final MapEntry(:key, :value) in values.entries)
    '${_plus(key)}=${_plus('$value')}',
].join('&');

String _plus(String text) => urlQuote(text, safe: ' ').replaceAll(' ', '+');

/// [text] without the `%` forms. Bytes that are no text become `\uFFFD`.
String urlUnquote(String text) => text.replaceAllMapped(
  _escapes,
  (found) => utf8.decode([
    for (final byte in found[0]!.substring(1).split('%'))
      int.parse(byte, radix: 16),
  ], allowMalformed: true),
);
