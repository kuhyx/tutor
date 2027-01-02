/// Gives an approved subject other modules: `reshape-subject` of the command
/// line. `reshape_build.dart` tells what the file with the shape holds.
///
/// It refuses, and writes nothing, when the shape is wrong, when a module is
/// being drafted, for a subject whose modules other files name, when an answer
/// is being written, or when the subject changed since it was read.
///
/// To draft the new modules before the learner sees them, run it on a copy of
/// the data folder and draft there; then run it on the live one with that copy,
/// whose new cards come along. The old folder is copied to
/// `backups/reshape-<time>-<id>/`, with a note on how to go back.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/merge_checks.dart';
import 'package:tutor_server/src/merge_undo.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/reshape_build.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_merger.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/web_pages.dart';

Json _shapeIn(File file) {
  final Object? raw;
  try {
    raw = jsonDecode(file.readAsStringSync());
  } on FileSystemException catch (error) {
    throw bad('cannot read the plan file ${file.path}: ${error.message}');
  } on FormatException catch (error) {
    throw bad('cannot read the plan file ${file.path}: ${error.message}');
  }
  if (raw is! Json) throw bad('${file.path} is not a JSON object');
  return raw;
}

/// Reshapes [subject] of [all] as the file [shape] says, and gives the lines to
/// print. The new cards come from [copy]. [isDry]: only says what it would do.
Future<List<String>> reshapeSubject(
  Curriculum all,
  String subject,
  File shape, {
  SubjectStore? copy,
  bool isDry = false,
}) async {
  if (gatedSubjects.contains(subject) || guardedSubjects.contains(subject)) {
    throw bad(
      "$subject's modules are keyed in other files; it cannot be reshaped",
    );
  }
  all.subjects.needMeta(subject);
  // First, so that each later change refuses.
  final before = filesOfSubjects(all.subjects, [subject]);
  final live = all.subjects.cards(subject);
  final shaped = await reshapedSubject(
    all,
    subject,
    _shapeIn(shape),
    copy == null
        ? const DraftedCards.none()
        : DraftedCards.of(copy, subject, {...live.keys}),
  );
  final modules = shaped.plan.modules;
  final summary =
      '${modules.length} modules; ${shaped.moved.length} of ${live.length} '
      'cards move, ${shaped.added.length} new';
  final lines = [
    for (final module in modules)
      [
        '${module.id}: ${module.status.name}, ${module.cards} cards',
        if (module.isPregenerated) ' (ahead)',
      ].join(),
    summary,
  ];
  if (isDry) return ['dry run, nothing written', ...lines];
  refuseInFlight(all);
  final backup = withFileLock(File('${all.state.root.path}/$mergeLock'), () {
    if (filesOfSubjects(all.subjects, [subject]) != before) {
      throw bad(
        'the subject changed meanwhile (the live server?); nothing written',
      );
    }
    return _write(all, subject, shaped, copy);
  });
  return ['reshaped', ...lines, 'undo: ${backup.path}/$undoFile'];
}

/// Copies the old files away, then writes [shaped]; gives the backup.
Directory _write(
  Curriculum all,
  String subject,
  ReshapedSubject shaped,
  SubjectStore? copy,
) {
  final root = all.state.root.path;
  final folder = all.subjects.folder(subject);
  final name = 'reshape-${folderTime(all.clock())}-$subject';
  final backup = Directory('$root/backups/$name');
  final kept = Directory('${backup.path}/$subject');
  if (kept.existsSync()) throw bad('${kept.path} is already there; try again');
  kept.createSync(recursive: true);
  for (final file in folder.listSync().whereType<File>()) {
    file.copySync('${kept.path}/${file.path.split('/').last}');
  }
  File('${backup.path}/$undoFile').writeAsStringSync(
    'reshape-subject $subject (data dir $root): its old files.\n'
    'Undo: copy them back, then set rev in meta.json above the present\n'
    "one's (a lower rev is never published). Cards taught since the\n"
    'reshape that are not here then name no card.\n'
    '  cp ${kept.path}/* ${folder.path}/\n',
  );
  writeJson(File('${folder.path}/$pinsFile'), shaped.pins);
  if (copy != null) _addPaths(folder, copy.folder(subject), shaped.added);
  all.subjects.commit(
    subject,
    all.subjects.needMeta(subject),
    Change(plan: shaped.plan, cards: shaped.cards, profile: shaped.profile),
  );
  return backup;
}

/// How to question him about the [added] cards comes along from [copy].
void _addPaths(Directory folder, Directory copy, List<String> added) {
  const name = 'paths.json';
  final file = File('${folder.path}/$name');
  final there = readJson(File('${copy.path}/$name'));
  final mine = file.existsSync() ? readJson(file) : const <String, Object?>{};
  if (there is! Json || mine is! Json) return;
  final more = {
    for (final id in added)
      if (there.containsKey(id)) id: there[id],
  };
  if (more.isNotEmpty) writeJson(file, {...mine, ...more});
}
