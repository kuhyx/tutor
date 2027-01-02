/// Before a tool writes to the files of a live server: a copy of the cards,
/// and the wait for a reply that is being written.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/curriculum.dart';

// A question older than this has no answer on its way.
const _fresh = Duration(minutes: 15);
const _pause = Duration(seconds: 2);

/// Whether the newest transcript in the folder [sessions] ends on a recent
/// message of the learner: then his reply is being written.
bool isReplying(
  Directory sessions,
  DateTime now, {
  required void Function(String) warn,
}) {
  if (!sessions.existsSync()) return false;
  final logs = [
    for (final entry in sessions.listSync())
      if (entry is File && entry.path.endsWith('.jsonl')) entry,
  ]..sort((a, b) => compareByCodePoint(a.path, b.path));
  final newest = logs.lastOrNull;
  if (newest == null || now.difference(newest.lastModifiedSync()) > _fresh) {
    return false;
  }
  final text = newest.readAsStringSync().trim();
  if (text.isEmpty) return false;
  final last = text.substring(text.lastIndexOf('\n') + 1);
  try {
    return switch (jsonDecode(last)) {
      {'type': 'learner'} => true,
      _ => false,
    };
  } on FormatException catch (error) {
    warn('unreadable last line in ${newest.path}: $error');
    return false;
  }
}

/// Waits until no reply to the learner is being written.
Future<void> untilIdle(Curriculum all) async {
  final sessions = Directory('${all.state.root.path}/sessions');
  while (isReplying(sessions, .now(), warn: all.warn)) {
    await Future<void>.delayed(_pause);
  }
}

/// Copies the cards of [subjects] to `backups/{tool}-{time}/`; gives the
/// folder.
Directory backUpCards(Curriculum all, List<String> subjects, String tool) {
  final at = DateTime.fromMillisecondsSinceEpoch(all.clock());
  String two(int number) => '$number'.padLeft(2, '0');
  final name = [
    '${all.state.root.path}/backups/$tool-',
    '${at.year}${two(at.month)}${two(at.day)}-',
    '${two(at.hour)}${two(at.minute)}${two(at.second)}',
  ].join();
  var target = Directory(name);
  for (var n = 2; target.existsSync(); n++) {
    target = Directory('$name-$n');
  }
  target.createSync(recursive: true);
  for (final subject in subjects) {
    final cards = File('${all.subjects.folder(subject).path}/cards.json');
    if (!cards.existsSync()) continue;
    final folder = Directory('${target.path}/$subject')..createSync();
    cards.copySync('${folder.path}/cards.json');
  }
  return target;
}
