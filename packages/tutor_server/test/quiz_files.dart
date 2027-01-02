/// What the drill and the reading write, for a comparison with Python.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/store.dart';

import 'subjects.dart';

/// [text] without what is random or the time of the write.
Object? _plain(String name, String text) {
  final same = text.replaceAllMapped(
    RegExp(r'((?:drill|read)-\d{8}-\d{6})-[0-9a-f]{4}'),
    (found) => found[1]!,
  );
  if (name.endsWith('/ledger.json')) {
    final rows = (jsonDecode(same) as Json)['entries']! as List<Object?>;
    return [for (final row in rows.cast<Json>()) row..remove('hmac')];
  }
  if (name.endsWith('/progress.json')) {
    // The time of a card that was read just now.
    return same.replaceAll(RegExp('"at": "202[7-9][^"]*"'), '"at": "now"');
  }
  if (!name.endsWith('.jsonl')) return same;
  return [
    for (final line in const LineSplitter().convert(same))
      (jsonDecode(line) as Json)
        ..remove('logged_at')
        ..remove('eid')
        ..remove(name.endsWith('/app_requests.jsonl') ? 'at' : ''),
  ];
}

/// The files of a mode below [root], without what is random.
Map<String, Object?> quizFiles(Directory root) => {
  for (final MapEntry(key: name, value: text) in filesOf(root).entries)
    if (!name.endsWith('.lock') && !name.endsWith('device_id'))
      name.replaceFirst(RegExp(r'-[0-9a-f]{4}\.jsonl$'), '.jsonl'): _plain(
        name,
        text,
      ),
};
