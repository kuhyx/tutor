/// Where a merge puts the old folders, and how to put them back.
library;

import 'dart:io';

import 'package:tutor_server/src/merge_build.dart';
import 'package:tutor_server/src/merge_map.dart';

/// The name of the file that says how to go back.
const undoFile = 'UNDO.txt';

const _tool = 'tutor subject';

/// [now], in ms, as a part of the name of a folder: `20270102-034500`.
String folderTime(int now) {
  final at = DateTime.fromMillisecondsSinceEpoch(now);
  String two(int number) => '$number'.padLeft(2, '0');
  return '${at.year}${two(at.month)}${two(at.day)}-'
      '${two(at.hour)}${two(at.minute)}${two(at.second)}';
}

/// The folder for what the merge to [into] takes away. It is never one that is
/// there already, and is not made here.
Directory mergeBackup(Directory root, String into, int now) {
  final path = '${root.path}/backups/merge-${folderTime(now)}-$into';
  var folder = Directory(path);
  for (var number = 2; folder.existsSync(); number++) {
    folder = Directory('$path-$number');
  }
  return folder;
}

List<String> _moveBack(String source, Directory backup, Directory root) => [
  '  mv ${backup.path}/$source ${root.path}/subjects/$source',
  '  $_tool unarchive $source --data ${root.path}',
];

/// What [undoFile] in [backup] says of the merge of [parts] to [merged].
String undoNote(
  Directory root,
  Directory backup,
  SubjectParts merged,
  List<SubjectParts> parts,
) {
  final into = merged.subject;
  final inOrder = byAge(parts);
  final sources = [for (final part in inOrder) part.subject];
  final gone = [
    for (final source in sources)
      if (source != into) source,
  ];
  final at = root.path;
  final away = '  mv $at/subjects/$into ${backup.path}/$into.merged';
  final back = [for (final one in gone) ..._moveBack(one, backup, root)];
  final forget = 'then remove ${gone.join(', ')} from $at/${MergeMap.name}.';
  final lines = gone.length < sources.length
      ? [
          'merge-subjects: $into absorbed ${gone.join(', ')} (data dir $at).',
          'The dirs here are byte-identical to what was merged.',
          '',
          'Undo. What was taught or reviewed in the absorbed',
          'modules since the merge stays with $into and is not given back; the',
          'copied events in log.jsonl stay and then name no card.',
          away,
          '  mv ${backup.path}/$into $at/subjects/$into',
          "  set rev in $at/subjects/$into/meta.json above the merged one's",
          '  (a lower rev is never published)',
          ...back,
          forget,
        ]
      : [
          'merge-subjects: ${gone.join(', ')} -> $into (data dir $at).',
          'The source dirs here are byte-identical to what was merged.',
          '',
          'Undo, while $into has no history (nothing taught, reviewed or',
          'flagged in it):',
          '  $_tool archive $into --data $at',
          away,
          ...back,
          forget,
          'The live worker re-publishes the sources and removes the merged',
          'subject from every device on its next sync (within a minute).',
          '',
          "Each source's own plan notes:",
          for (final part in inOrder) '  ${part.subject}: ${part.plan.notes}',
        ];
  return '${lines.join('\n')}\n';
}
