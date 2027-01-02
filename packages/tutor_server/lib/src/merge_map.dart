/// Which subject took in one that is gone: `subject_merges.json`.
///
/// A device may still have the old id as the subject that he is in; the worker
/// asks here for the new one.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

const _longest = 8; // merges after each other; more are a loop

/// The ids of the merged subjects in one data folder.
class MergeMap {
  /// In the data folder [root].
  const new(this.root);

  /// The name of the file.
  static const name = 'subject_merges.json';

  /// The data folder.
  final Directory root;

  File get _file => File('${root.path}/$name');

  /// The subject that is there now, by each id that is gone.
  Map<String, String> read() => switch (readJson(_file)) {
    final Json raw => {
      for (final MapEntry(key: gone, value: now) in raw.entries)
        if (now is String && isSlug(gone) && isSlug(now)) gone: now,
    },
    _ => {},
  };

  /// [subject], or the one that it is a part of now.
  String resolve(String subject) {
    final known = read();
    var now = subject;
    for (var left = _longest; left > 0 && known.containsKey(now); left--) {
      now = known[now]!;
    }
    return now;
  }

  /// Notes that [into] took in [gone]; what led to one of these leads on.
  void note(List<String> gone, String into) {
    final all = {
      for (final MapEntry(:key, :value) in read().entries)
        key: gone.contains(value) ? into : value,
      for (final one in gone) one: into,
    };
    writeJson(_file, {
      for (final key in all.keys.toList()..sort(compareByCodePoint))
        key: all[key],
    });
  }
}
