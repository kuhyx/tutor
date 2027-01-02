/// The signed report of a unit with each revision, and the signed rows by which
/// leetcode-guard pays for the theory that is learned again.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/postmortem/evidence.dart';
import 'package:tutor_server/src/postmortem/pm_files.dart';
import 'package:tutor_server/src/rework_history.dart';
import 'package:tutor_server/src/signed_doc.dart';
import 'package:tutor_server/src/store.dart';

const _kind = 'postmortem_report';

String _nameOf(FileSystemEntity entry) => entry.path.split('/').last;

List<Json> _revisionsIn(Json? report) => switch (report?['revisions']) {
  final List<Object?> rows => [...rows.whereType<Json>()],
  _ => [],
};

/// The reports of all units.
class Reports {
  /// In [files], signed by [docs].
  const new(this.files, this.docs);

  /// Where they are.
  final PostmortemFiles files;

  /// Who signs.
  final SignedDocs docs;

  Json? _read(File file) => switch (docs.read(file)) {
    final Json found when found['kind'] == _kind => found,
    _ => null,
  };

  /// The revisions of [unit], the oldest first.
  List<Json> of(String subject, String unit) =>
      _revisionsIn(_read(files.report(subject, unit)));

  /// The problems that an earlier post-mortem of [unit] saw.
  Set<String> seen(String subject, String unit) => {
    for (final entry in of(subject, unit))
      if (entry['seen'] case final List<Object?> rows) ...rows.map(pythonStrOf),
  };

  /// Each genuine report, by subject and unit.
  List<Json> all() {
    List<T> inside<T extends FileSystemEntity>(Directory folder) =>
        [...folder.listSync().whereType<T>()]
          ..sort((a, b) => compareByCodePoint(a.path, b.path));
    return [
      if (files.root.existsSync())
        for (final folder in inside<Directory>(files.root))
          if (!ownFolders.contains(_nameOf(folder)))
            for (final file in inside<File>(folder))
              if (file.path.endsWith('.json') &&
                  _nameOf(file) != 'lessons.json')
                ?_read(file),
    ];
  }

  /// How many problems each unit but [unit] solved at once after its theory.
  List<Json> besides(String unit) => [
    for (final report in all())
      if (report['unit'] != unit)
        if (_revisionsIn(report).lastOrNull case final last?)
          {
            'unit': report['unit'],
            'rev': last['rev'],
            'post': objectsIn([last['one_shot']]).firstOrNull?['post'],
          },
  ];

  /// The newest revision of [unit], with its subject; null without a report.
  Json? latest(String unit) {
    for (final report in all()) {
      if (report['unit'] != unit) continue;
      if (_revisionsIn(report).lastOrNull case final last?) {
        return {...last, 'subject': report['subject']};
      }
    }
    return null;
  }

  /// Adds [entry] as the next revision; whether it was written.
  bool add(String subject, String unit, Json entry) =>
      docs.write(files.report(subject, unit), {
        'kind': _kind,
        'subject': subject,
        'unit': unit,
        'revisions': [...of(subject, unit), entry],
      });

  /// Adds the row that pays for [revision] of [unit], from [at] on; whether it
  /// was written.
  bool addRevision(FinishedUnit unit, int revision, double at) =>
      docs.append(files.revisions, {
        'kind': 'postmortem_rev',
        'entry_id': 'pm:${unit.subject}:${unit.unit}:$revision',
        'day': localDay(at).day,
        'detail': {
          'unit': unit.unit,
          'subject': unit.subject,
          'modules': unit.modules,
          'rev': revision,
          'at': at,
        },
      });
}
