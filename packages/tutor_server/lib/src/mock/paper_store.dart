/// The files of the mocks: `mocks/<id>.json` for those that began, and
/// `mocks_ready/<id>.json` for those that wait.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/mock/paper.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// How many that began are kept.
const _kept = 20;

/// How many of them a new paper must not repeat.
const _recent = 6;

/// The mocks of one data folder.
class PaperStore {
  /// In the folder [root]; [warn] is told of a broken file.
  new(this.root, {required this.warn});

  /// The data folder.
  final Directory root;

  /// Gets a line for the log.
  final void Function(String line) warn;

  late final _begun = Directory('${root.path}/mocks');
  late final _waiting = Directory('${root.path}/mocks_ready');

  /// The files in [folder], the oldest first.
  List<File> _files(Directory folder) {
    if (!folder.existsSync()) return [];
    final found =
        [
          for (final file in folder.listSync().whereType<File>())
            if (file.path.endsWith('.json')) (file, file.lastModifiedSync()),
        ]..sort((one, other) {
          final older = one.$2.compareTo(other.$2);
          return older == 0
              ? compareByCodePoint(one.$1.path, other.$1.path)
              : older;
        });
    return [for (final (file, _) in found) file];
  }

  Paper? _read(File file) {
    try {
      if (pythonJsonDecodeBytes(file.readAsBytesSync()) case final Json data) {
        return Paper(data);
      }
      warn('the mock ${file.path} is not an object');
    } on FormatException catch (error) {
      warn('the mock ${file.path} is unreadable: ${error.message}');
    } on FileSystemException catch (error) {
      warn('the mock ${file.path} is unreadable: ${error.message}');
    }
    return null;
  }

  void _write(Directory folder, Paper paper) {
    folder.createSync(recursive: true);
    File('${folder.path}/${paper.id}.tmp')
      ..writeAsStringSync(pythonJsonEncode(paper.data))
      ..renameSync('${folder.path}/${paper.id}.json');
  }

  /// Writes [paper], which began, and drops the oldest.
  void save(Paper paper) {
    _write(_begun, paper);
    final files = _files(_begun);
    for (final file in files.take(max(0, files.length - _kept))) {
      file.deleteSync();
    }
  }

  /// The one that began as [id]. Throws a [RequestError] when there is none.
  Paper load(String id) {
    final file = File('${_begun.path}/$id.json');
    final paper = file.existsSync() ? _read(file) : null;
    return paper ??
        (throw RequestError(.badRequest, 'unknown mock ${pythonReprOf(id)}'));
  }

  /// How many wait.
  int get waiting => _files(_waiting).length;

  /// Lets [paper] wait.
  void stock(Paper paper) => _write(_waiting, paper);

  /// Takes the oldest one that waits. A broken one is dropped.
  Paper? take() {
    for (final file in _files(_waiting)) {
      final paper = _read(file);
      file.deleteSync();
      if (paper != null) return paper;
    }
    return null;
  }

  Set<String> _drillsIn(Iterable<Paper> papers) => {
    for (final paper in papers)
      for (final task in paper.tasks)
        if (task.key['drill'] case final String id when id.isNotEmpty) id,
  };

  /// The SQL drills of the newest ones that began.
  Set<String> recentDrills() {
    final files = _files(_begun);
    return _drillsIn(
      files.skip(max(0, files.length - _recent)).map(_read).nonNulls,
    );
  }

  /// The programs and the SQL drills of those that wait.
  ({Set<String> programs, Set<String> drills}) used() {
    final papers = _files(_waiting).map(_read).nonNulls.toList();
    return (
      programs: {
        for (final paper in papers)
          for (final task in paper.tasks)
            if (task.shown['code'] case final String code when code.isNotEmpty)
              code,
      },
      drills: _drillsIn(papers),
    );
  }
}
