/// The signed files from which leetcode-guard decides whether the theory of a
/// unit is done (`DOCS-contract-module-state.md`).
///
/// [LearnedState] brings them up to date after each change of a card, a plan
/// or the log, through [WatchedStore] and [WatchedLog], and at the start. When
/// it fails it says so and stops nothing: the change before it is on disk.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/module_rows.dart';
import 'package:tutor_server/src/module_status.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/review_due.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The subjects that a guard asks about.
const guardedSubjects = {
  'leetcode-easy-algorithms-in-typescript',
  'javascript-and-pandas-for-leetcode-easy',
  'mysql-8-for-timed-sql-coding-tests-joins-and',
};

/// The version of the file with the states.
const moduleStateVersion = 1;
const _heldVersion = 1;
const _teaching = {'taught', 'untaught', 'review', 'flag'};

/// The signed files in one data folder.
class LearnedState {
  /// In [root], signed with [keyFile]; [warn] gets each failure.
  new(this.root, {required this.keyFile, required this.warn});

  /// The data folder.
  final Directory root;

  /// The signing key.
  final File keyFile;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  late final _store = SubjectStore(root, warn: warn);

  /// The rows.
  File get file => File('${root.path}/module_state.json');

  /// What a writer of them holds.
  File get lock => File('${root.path}/module_state.lock');

  /// Only to show: each module that is not done, with the cards that hold it.
  File get heldFile => File('${root.path}/module_held.json');

  /// Adds a row for each module of [subject] that differs from its last one,
  /// at [at] in seconds; with [all] also for one that has no row that counts.
  void recordModules(String subject, double at, {bool all = false}) => _try(
    'module state of $subject',
    (key) => _updateModules(subject, at, key, all: all),
  );

  /// Writes the due times of [subject] that changed.
  void recordDue(String subject, double at) => _try(
    'review due of $subject',
    (key) => updateDue(_store, subject, at, key),
  );

  /// Writes what is true now for each subject that a guard asks about.
  void backfill(double at) {
    for (final subject in _sorted(guardedSubjects)) {
      recordModules(subject, at, all: true);
      recordDue(subject, at);
    }
  }

  void _try(String what, void Function(List<int> key) write) {
    final key = readKey(keyFile, warn: warn);
    if (key == null) return warn('$what not recorded: no signing key');
    try {
      write(key);
    } on IOException catch (error) {
      warn('$what not recorded: $error');
    } on FormatException catch (error) {
      warn('$what not recorded: $error');
    } on LedgerError catch (error) {
      warn('$what not recorded: $error');
    } on RequestError catch (error) {
      warn('$what not recorded: $error');
    }
  }

  void _updateModules(
    String subject,
    double at,
    List<int> key, {
    required bool all,
  }) => withFileLock(lock, () {
    final rows = readRows(file);
    final signed = latestStates(rows, key);
    final again = all ? shadowedModules(rows, key, at) : const <ModuleRef>{};
    final fresh = <Json>[];
    final held = <String, Object?>{};
    for (final MapEntry(key: module, value: status) in cardStatuses(
      _store,
      subject,
    ).entries) {
      final ref = (subject, module);
      final was = signed[ref];
      // What was done stays so while each live card is taught.
      final isDone = was ?? false ? status.isDone : status.isReady;
      if (!isDone && status.live.isNotEmpty) held[module] = status.held;
      // No row already reads as not done.
      final isKnown = was == isDone || (was == null && !isDone && !all);
      if (isKnown && !again.contains(ref)) continue;
      fresh.add(
        moduleRow([...rows, ...fresh], ref, isDone: isDone, at: at, key: key),
      );
    }
    if (fresh.isNotEmpty) {
      writeRows(file, [...rows, ...fresh], version: moduleStateVersion);
    }
    _writeHeld(subject, held);
  });

  void _writeHeld(String subject, Json held) => writePrivate(heldFile, {
    'version': _heldVersion,
    'subjects': {..._heldBefore(), subject: held},
  });

  Json _heldBefore() {
    if (!heldFile.existsSync()) return {};
    try {
      return switch (pythonJsonDecodeBytes(heldFile.readAsBytesSync())) {
        {'version': _heldVersion, 'subjects': final Json subjects} => subjects,
        _ => {},
      };
    } on FileSystemException catch (error) {
      warn('${heldFile.path} unreadable, rewritten: $error');
    } on FormatException catch (error) {
      warn('${heldFile.path} unreadable, rewritten: $error');
    }
    return {};
  }
}

List<String> _sorted(Iterable<String> subjects) =>
    subjects.toList()..sort(compareByCodePoint);

/// The subjects; a new card or plan brings [LearnedState] up to date.
class WatchedStore extends SubjectStore {
  /// In the folder of [state]; [clock] gives the time in ms.
  new(this.state, this.clock) : super(state.root, warn: state.warn);

  /// The files for the guard.
  final LearnedState state;

  /// The time in ms.
  final int Function() clock;

  @override
  void commit(String subject, Meta meta, [Change change = const Change()]) {
    super.commit(subject, meta, change);
    if (!guardedSubjects.contains(subject)) return;
    if (change.cards != null) state.recordModules(subject, clock() / 1000);
    if (change.cards != null || change.plan != null) {
      state.recordDue(subject, clock() / 1000);
    }
  }
}

/// The log; a new event of a card brings [LearnedState] up to date.
class WatchedLog extends LearningLog {
  /// In the folder of [state]; [clock] gives the time in ms.
  new(this.state, this.clock) : super(state.root, warn: state.warn);

  /// The files for the guard.
  final LearnedState state;

  /// The time in ms.
  final int Function() clock;

  @override
  List<Json> append(Iterable<Json> events) {
    final fresh = super.append(events);
    final subjects = {
      for (final event in fresh)
        if (event['s'] case final String subject
            when guardedSubjects.contains(subject))
          subject,
    };
    for (final subject in _sorted(subjects)) {
      final isTaught = fresh.any(
        (event) => _teaching.contains(event['k']) && event['s'] == subject,
      );
      if (isTaught) state.recordModules(subject, clock() / 1000);
      state.recordDue(subject, clock() / 1000);
    }
    return fresh;
  }
}
