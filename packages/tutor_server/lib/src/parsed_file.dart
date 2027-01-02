/// What a file holds, parsed once for as long as its bytes stay the same.
///
/// Each pick looks at every card and at the whole log, 12 MB in all, and a
/// parse takes far longer than a read. The bytes are read and compared each
/// time, so a change is never missed, whoever makes it.
library;

import 'dart:io';
import 'dart:typed_data';

/// Keeps what [T] the last files held.
class ParsedFiles<T> {
  /// Parses with [_parse]. Nobody may change what it gives.
  new(this._parse);

  /// More than the subjects of a learner.
  static const _most = 64;

  final T Function(Uint8List bytes) _parse;
  final Map<String, (Uint8List, T)> _known = {};

  /// What [file] holds.
  T read(File file) {
    final bytes = file.readAsBytesSync();
    // Put back below, so that the first key is the one not asked for longest.
    final known = _known.remove(file.path);
    final value = known != null && _same(known.$1, bytes)
        ? known.$2
        : _parse(bytes);
    if (_known.length >= _most) _known.remove(_known.keys.first);
    _known[file.path] = (bytes, value);
    return value;
  }
}

bool _same(Uint8List one, Uint8List other) {
  final length = one.length;
  if (length != other.length) return false;
  final words = length ~/ 8;
  final a = Uint64List.sublistView(one, 0, words * 8);
  final b = Uint64List.sublistView(other, 0, words * 8);
  for (var at = 0; at < words; at++) {
    if (a[at] != b[at]) return false;
  }
  for (var at = words * 8; at < length; at++) {
    if (one[at] != other[at]) return false;
  }
  return true;
}
