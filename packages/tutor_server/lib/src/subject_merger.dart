/// Merges whole subjects into one: `merge-subjects` of the command line, see
/// `DOCS-contract-merge.md`.
///
/// It refuses, and writes nothing, when a file names a subject that goes (the
/// events of the log never change), when a source is not at rest, when an
/// answer is being written, or when a source changed since it was read.
///
/// The merged subject is made beside the others and then gets its name in one
/// step. Each source moves as it is to `backups/merge-<time>-<into>/`, with a
/// note on how to go back, and is archived, so that the worker takes it from
/// each device. One of the sources may be the one that stays: then the others
/// may have a history too, and it is copied.
library;

import 'dart:convert';
import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/draw_ledger.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/merge_absorb.dart';
import 'package:tutor_server/src/merge_build.dart';
import 'package:tutor_server/src/merge_checks.dart';
import 'package:tutor_server/src/merge_map.dart';
import 'package:tutor_server/src/merge_undo.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// Every file of [subjects], as it is now. Equal texts are equal files.
String filesOfSubjects(SubjectStore store, List<String> subjects) => jsonEncode(
  {
    for (final subject in subjects)
      for (final file in store.folder(subject).listSync().whereType<File>())
        '$subject/${file.path.split('/').last}': base64Encode(
          file.readAsBytesSync(),
        ),
  }.entries.map((one) => '${one.key} ${one.value}').toList()..sort(),
);

/// Refuses while an answer to the learner is being written.
void refuseInFlight(Curriculum all) {
  final sessions = Directory('${all.state.root.path}/sessions');
  if (isReplyInFlight(sessions, DateTime.now(), warn: all.warn)) {
    throw bad('a reply is in flight; run it again once the tutor has answered');
  }
}

typedef _Ready = ({
  SubjectParts merged,
  List<SubjectParts> parts,
  String before,
});

/// Merges subjects of one data folder.
class SubjectMerger {
  /// Of [all]; [openSession] finds the open session of a subject.
  new(this.all, {required this.openSession}) : _map = MergeMap(all.state.root);

  /// The subjects.
  final Curriculum all;

  /// The transcript of the session that is open on a subject, if there is one.
  final File? Function(String subject) openSession;

  final MergeMap _map;

  Directory get _root => all.state.root;

  /// Merges [sources] into [into], with [title] and [goal] (empty for the usual
  /// one), and gives the lines to print. [isDry]: only says what it would do.
  List<String> merge(
    List<String> sources, {
    required String into,
    required String title,
    String goal = '',
    bool isDry = false,
  }) {
    final (:merged, :parts, :before) = _prepare(
      [
        ...{...sources},
      ],
      into,
      title,
      goal,
    );
    if (isDry) {
      final copied = _history(into, parts).length;
      return [
        'dry run, nothing written',
        ..._changes(merged, parts, mergeBackup(_root, into, all.clock())),
        if (copied > 0) '  copy $copied events to $into',
      ];
    }
    refuseInFlight(all);
    final backup = withFileLock(
      File('${_root.path}/$mergeLock'),
      () => _write(merged, parts, before),
    );
    return [
      'merged',
      ..._changes(merged, parts, backup),
      'undo: ${backup.path}/$undoFile',
    ];
  }

  _Ready _prepare(
    List<String> sources,
    String into,
    String title,
    String goal,
  ) {
    final store = all.subjects;
    final isAbsorbing = sources.contains(into);
    if (!isAbsorbing &&
        (store.folder(into).existsSync() || _map.read().containsKey(into))) {
      throw bad('$into already exists, or was merged away; pick a new id');
    }
    sources.forEach(store.needMeta);
    // First, so that each later change refuses the move.
    final before = filesOfSubjects(store, sources);
    final parts = [
      for (final source in sources) SubjectParts.read(store, source),
    ];
    refuseNamed(_root, into, sources);
    refuseTies(all, into, sources, openSession: openSession);
    SubjectParts built(List<SubjectParts> from) => mergedSubject(
      from,
      into: into,
      title: title,
      goal: goal.isEmpty ? usualGoal(title, parts) : goal,
      now: all.clock(),
    );
    final merged = isAbsorbing
        ? asNextOf(
            parts.firstWhere((part) => part.subject == into),
            built(withoutTwins(parts, into).$1),
          )
        : built(parts);
    return (merged: merged, parts: parts, before: before);
  }

  /// The checked events of the absorbed subjects, for [into]; none when it is
  /// a new subject.
  List<Json> _history(String into, List<SubjectParts> parts) {
    final absorbed = {for (final part in parts) part.subject};
    if (!absorbed.remove(into)) return const [];
    final events = all.log.read();
    final skip = twinsWithHistory(events, into, withoutTwins(parts, into).$2);
    final now = all.clock();
    final copied = copiedEvents(
      events,
      into: into,
      absorbed: absorbed,
      skip: skip,
      newId: () => all.events.ids.next(at: now),
    );
    checkCopies(events, copied, into: into, absorbed: absorbed, skip: skip);
    return copied;
  }

  Directory _write(
    SubjectParts merged,
    List<SubjectParts> parts,
    String before,
  ) {
    final store = all.subjects;
    final into = merged.subject;
    final sources = [for (final part in parts) part.subject];
    final gone = [...sources]..remove(into);
    final target = store.folder(into);
    final isAbsorbing = gone.length < sources.length;
    if (!isAbsorbing && target.existsSync()) {
      throw bad('$into appeared meanwhile; nothing written');
    }
    final copied = _history(into, parts); // may refuse: before any write
    final made = Directory('${target.parent.path}/.merge-$into.tmp');
    // That of a run that crashed, which nobody saw.
    if (made.existsSync()) made.deleteSync(recursive: true);
    merged.write(made);
    if (filesOfSubjects(store, sources) != before) {
      made.deleteSync(recursive: true);
      throw bad(
        'a source changed while merging (the live server?); nothing written',
      );
    }
    final backup = mergeBackup(_root, into, all.clock())
      ..createSync(recursive: true);
    File('${backup.path}/$undoFile')
        .writeAsStringSync(undoNote(_root, backup, merged, parts));
    if (isAbsorbing) target.renameSync('${backup.path}/$into');
    made.renameSync(target.path);
    for (final source in gone) {
      store.folder(source).renameSync('${backup.path}/$source');
    }
    final at = all.clock();
    all.log.append([
      for (final source in gone) all.events.archive(source, at),
      ...copied,
    ]);
    _map.note(gone, into);
    _carry(merged, gone);
    return backup;
  }

  /// What names a subject outside of its folder, now for [merged].
  void _carry(SubjectParts merged, List<String> gone) {
    final drawn = DrawLedger(all.subjects);
    drawn.note(merged.subject, [
      for (final ref in drawn.asked())
        if (ref.split('/') case [final subject, final card, ...]
            when gone.contains(subject) && merged.cards.containsKey(card))
          card,
    ]);
    final guarded = [
      ...{merged.subject, ...gone}.where(guardedSubjects.contains),
    ]..sort(compareByCodePoint);
    for (final subject in guarded) {
      final at = all.clock() / 1000;
      all.state
        ..recordModules(subject, at, all: true)
        ..recordDue(subject, at);
    }
  }

  static List<String> _changes(
    SubjectParts merged,
    List<SubjectParts> parts,
    Directory backup,
  ) {
    final into = merged.subject;
    final names = merged.files().keys.toList()..sort(compareByCodePoint);
    final gone = parts.where((part) => part.subject != into).length;
    final archived =
        'append $gone subject_archive events to log.jsonl (the worker deletes '
        'subjects/<source> from RTDB, bumps rev.catalog)';
    final mapped =
        'map each source -> $into in ${MergeMap.name} (the worker points '
        'prefs.current_subject at $into when it names a source)';
    return [
      ...mergeSummary(merged, parts),
      'changes:',
      '  write subjects/$into/ (${names.join(', ')})',
      for (final SubjectParts(:subject) in parts)
        '  move subjects/$subject -> ${backup.path}/$subject',
      '  write ${backup.path}/$undoFile',
      '  $archived',
      '  $mapped',
    ];
  }
}
