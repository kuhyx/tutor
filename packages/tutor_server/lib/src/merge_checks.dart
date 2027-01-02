/// What refuses a merge: a file, another subject or an open session that names
/// a subject which goes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/draw_ledger.dart';
import 'package:tutor_server/src/merge_map.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

/// The lock of whoever moves the folders of subjects.
const mergeLock = 'merge.lock';

/// Not read: a folder of a subject names no other one, a backup is old, and
/// the map and the lock belong to the merge.
const Set<String> _unread = {'subjects', 'backups', MergeMap.name, mergeLock};

/// What happened, not what is to come: this may still name a subject that is
/// gone.
const Set<String> _past = {
  'log.jsonl', 'sessions', 'requests_done.jsonl', 'redraft', //
  'ledger.json', DrawLedger.name, 'module_state.json', 'module_held.json',
  'review_due.json',
};
const _shown = 5;

/// A session with no word for a day was left; its card is taught again.
const _left = Duration(hours: 24);

/// A message older than this waits for no answer.
const _fresh = Duration(minutes: 15);

String _nameOf(FileSystemEntity entry) => entry.path.split('/').last;

/// The files under [root] that name each of [ids] as a value, or as a part of a
/// key or a path.
///
/// An id counts between `"`, `/` or `:` and one of these or `.`, never in a text
/// or in a longer id.
Map<String, List<String>> filesNaming(Directory root, List<String> ids) {
  final word = ids.map(RegExp.escape).join('|');
  final pattern = RegExp('["/:]($word)["/:.]');
  final found = <String, List<String>>{};
  void readFolder(Directory folder, String path) {
    final folders = <Directory>[];
    final files = <String>[];
    for (final entry in folder.listSync(followLinks: false)) {
      final name = _nameOf(entry);
      if (path.isEmpty && _unread.contains(name)) continue;
      // A socket, or a link to nothing, has no text.
      if (entry is Directory) {
        folders.add(entry);
      } else if (FileSystemEntity.isFileSync(entry.path)) {
        files.add(name);
      }
    }
    for (final name in files..sort(compareByCodePoint)) {
      final text = utf8.decode(
        File('${folder.path}/$name').readAsBytesSync(),
        allowMalformed: true,
      );
      final hits = {
        for (final hit in pattern.allMatches('/$path$name\n$text')) hit[1]!,
      };
      for (final id in hits) {
        (found[id] ??= []).add('$path$name');
      }
    }
    folders.sort((one, other) => compareByCodePoint(one.path, other.path));
    for (final inner in folders) {
      readFolder(inner, '$path${_nameOf(inner)}/');
    }
  }

  try {
    readFolder(root, '');
  } on FileSystemException catch (error) {
    throw bad('cannot read ${error.path} to look for the subjects: $error');
  }
  return found;
}

/// Refuses when a file under [root] names a subject that goes. One that
/// [into] absorbs may have a past.
void refuseNamed(Directory root, String into, List<String> sources) {
  final isAbsorbed = sources.contains(into);
  final found = filesNaming(root, [
    for (final source in sources)
      if (source != into) source,
    if (!isAbsorbed) into,
  ]);
  final lines = [
    for (final id in found.keys.toList()..sort(compareByCodePoint))
      if ([
            for (final file in found[id]!)
              if (!isAbsorbed || !_past.contains(file.split('/').first)) file,
          ]
          case final files when files.isNotEmpty)
        [
          '$id: ${files.take(_shown).join(', ')}',
          if (files.length > _shown) ' (+${files.length - _shown} more)',
        ].join(),
  ];
  if (lines.isNotEmpty) {
    throw bad('these files name a subject of the merge: ${lines.join('; ')}');
  }
}

/// Refuses when another subject needs one that goes, or when a session of one
/// that [into] absorbs is open. [openSession] finds that of a subject.
void refuseTies(
  Curriculum all,
  String into,
  List<String> sources, {
  required File? Function(String subject) openSession,
}) {
  final gone = {...sources}..remove(into);
  for (final name in all.subjects.subjects()) {
    if (sources.contains(name)) continue;
    for (final module in [...?all.subjects.plan(name)?.modules]) {
      final hit = {
        for (final ref in module.needs)
          if (ref.split('/').first case final one when gone.contains(one)) one,
      }.toList()..sort(compareByCodePoint);
      if (hit.isEmpty) continue;
      throw bad(
        '$name/${module.id} needs ${reprOf(hit)}; merge $name too, or edit it',
      );
    }
  }
  if (!sources.contains(into)) return;
  for (final source in gone.toList()..sort(compareByCodePoint)) {
    final session = openSession(source);
    if (session == null) continue;
    final quiet =
        all.clock() - session.lastModifiedSync().millisecondsSinceEpoch;
    if (quiet < _left.inMilliseconds) {
      final name = _nameOf(session).replaceFirst(RegExp(r'\.[^.]*$'), '');
      throw bad('session $name is open on $source; finish or stop it first');
    }
  }
}

/// Whether the newest transcript in [sessions] ends with a message of the
/// learner that is not old at [now]. The script of the deploy asks the same.
bool isReplyInFlight(
  Directory sessions,
  DateTime now, {
  required void Function(String) warn,
}) {
  if (!sessions.existsSync()) return false;
  final logs = [
    for (final entry in sessions.listSync())
      if (entry.path.endsWith('.jsonl')) entry.path,
  ]..sort(compareByCodePoint);
  if (logs.isEmpty) return false;
  final newest = File(logs.last);
  if (now.difference(newest.lastModifiedSync()) > _fresh) return false;
  final text = pythonStrip(newest.readAsStringSync());
  if (text.isEmpty) return false;
  try {
    return switch (pythonJsonDecode(text.split('\n').last)) {
      final Json last => last['type'] == 'learner',
      _ => false,
    };
  } on FormatException catch (error) {
    warn('unreadable last line in ${newest.path}: ${error.message}');
    return false;
  }
}
