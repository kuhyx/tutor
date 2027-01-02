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
    // Put back below, so that the first key is the one not asked for longest.
    final known = _known.remove(file.path);
    final (Uint8List, T) now;
    if (known != null && _holds(file, known.$1)) {
      now = known;
    } else {
      final bytes = file.readAsBytesSync();
      now = (bytes, _parse(bytes));
    }
    if (_known.length >= _most) _known.remove(_known.keys.first);
    _known[file.path] = now;
    return now.$2;
  }
}

/// Where each comparison reads, a part at a time. To read a large file into
/// new memory takes the system longer than the comparison, and holds up every
/// other isolate meanwhile.
final _part = Uint8List(1 << 18);

/// Whether [file] holds [bytes].
bool _holds(File file, Uint8List bytes) {
  final open = file.openSync();
  try {
    var at = 0;
    while (true) {
      final count = open.readIntoSync(_part);
      if (count == 0) return at == bytes.length;
      if (at + count > bytes.length || !_isAt(bytes, at, count)) return false;
      at += count;
    }
  } finally {
    open.closeSync();
  }
}

/// Whether [bytes] has the first [count] of [_part] at [start].
bool _isAt(Uint8List bytes, int start, int count) {
  var at = 0;
  // After a short read, the rest is at no multiple of 8.
  if ((bytes.offsetInBytes + start) % 8 == 0) {
    final words = count ~/ 8;
    final a = Uint64List.sublistView(bytes, start, start + words * 8);
    final b = Uint64List.sublistView(_part, 0, words * 8);
    for (var word = 0; word < words; word++) {
      if (a[word] != b[word]) return false;
    }
    at = words * 8;
  }
  for (; at < count; at++) {
    if (bytes[start + at] != _part[at]) return false;
  }
  return true;
}
