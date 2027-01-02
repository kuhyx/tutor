/// A file that the app sent in parts, in `uploads/{ulid}`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const _longestPart = 262144;

/// The file in [node], which has [parts] parts in base64 and the hash [hash].
/// A [FormatException] says what is wrong with it.
Uint8List uploadedBytes(Object? node, {required int parts, Object? hash}) {
  if (node is! Map) throw const FormatException('the upload is missing');
  final text = StringBuffer();
  for (var at = 1; at <= parts; at++) {
    final part = node['c${'$at'.padLeft(4, '0')}'];
    if (part is! String || part.isEmpty || part.length > _longestPart) {
      throw const FormatException(
        'the upload is incomplete or a chunk is too long',
      );
    }
    text.write(part);
  }
  final Uint8List bytes;
  try {
    bytes = base64.decode('$text');
  } on FormatException {
    throw const FormatException('the upload is not base64');
  }
  if ('${sha256.convert(bytes)}' != hash) {
    throw const FormatException('the upload does not match its sha256');
  }
  return bytes;
}
