/// Where the post-mortems read and write (`DOCS-contract-postmortem.md`).
library;

import 'dart:io';

import 'package:tutor_server/src/lessons.dart';

/// The folders beside the reports that hold no subject.
const ownFolders = {'applied', 'dry', 'failed', 'tasks'};

/// [name] if it can name a file; a [FormatException] if not.
String fileNameOf(String name) => isPostmortemName(name)
    ? name
    : throw FormatException("not a slug: '$name'");

/// The files.
class PostmortemFiles {
  /// The post-mortems in [root], the files of leetcode-guard in [guard].
  const new({required this.root, required this.guard});

  /// Ours.
  final Directory root;

  /// The signed wishes come from here.
  final Directory guard;

  /// The signed report of [unit], with each revision.
  File report(String subject, String unit) =>
      File('${root.path}/${fileNameOf(subject)}/${fileNameOf(unit)}.json');

  /// A signed row for each revision that was applied; the guard reads it.
  File get revisions => File('${root.path}/revisions.json');

  /// The mark that [revision] of [unit] failed: nothing tries it again until
  /// kuhy says so.
  File failed(String unit, int revision) =>
      File('${root.path}/failed/${fileNameOf(unit)}-$revision.json');

  /// Drops all marks of [unit] that say `failed`, so that the server tries it
  /// again; gives how many there were.
  int clearFailed(String unit) {
    final folder = Directory('${root.path}/failed');
    if (!folder.existsSync()) return 0;
    final start = '${fileNameOf(unit)}-';
    final marks = [
      for (final file in folder.listSync().whereType<File>())
        if (file.uri.pathSegments.last case final name
            when name.startsWith(start) && name.endsWith('.json'))
          file,
    ];
    for (final mark in marks) {
      mark.deleteSync();
    }
    return marks.length;
  }

  /// The mark that the approved part of [revision] was applied.
  File applied(String unit, int revision) =>
      File('${root.path}/applied/${fileNameOf(unit)}-$revision.json');

  /// The tasks for the todo app that are not filed yet.
  Directory get tasks => Directory('${root.path}/tasks');

  /// What the last trial run of [unit] found.
  File trial(String unit) => File('${root.path}/dry/${fileNameOf(unit)}.json');

  /// What the running one does, to show it.
  File get progress => File('${root.path}/progress.json');

  /// The finished units, signed by the guard.
  File get finishes => File('${guard.path}/unit_finish.json');

  /// The wish for a trial run, signed by the guard.
  File get wishes => File('${guard.path}/postmortem_dry_run.json');
}
