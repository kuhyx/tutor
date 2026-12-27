/// How much of a subject is learned, for a host app that shows it in its own
/// screens (DOCS-embed.md).
library;

import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:rtdb_relay/rtdb_relay.dart' show RelayFirebaseConfig;
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/model/plan.dart';
import 'package:tutor/ui/tutor_view.dart' show hostServices;

/// The tutor's own verdict on one subject; no one can set it by hand.
@immutable
class SubjectProgress {
  /// Creates the verdict.
  const new({required this.learned, required this.modules, required this.done});

  /// Reads it from the subject as the PC published it.
  factory of(SubjectData data) {
    final modules = data.plan?.modules ?? const [];
    return SubjectProgress(
      learned: modules.where((m) => m.status == ModuleStatus.mastered).length,
      modules: modules.length,
      done: data.meta.retained,
    );
  }

  /// Modules whose every card was remembered in a review.
  final int learned;

  /// Modules of the plan.
  final int modules;

  /// Whether every module is learned.
  final bool done;

  @override
  bool operator ==(Object other) =>
      other is SubjectProgress &&
      other.learned == learned &&
      other.modules == modules &&
      other.done == done;

  @override
  int get hashCode => Object.hash(learned, modules, done);

  @override
  String toString() => '$learned of $modules modules${done ? ', done' : ''}';
}

/// The progress of [subject] now, and again each time the PC changes it.
///
/// It asks the user for nothing: with no session or no key on this device it
/// ends without a value, so a host listens again once `TutorView` was open.
/// Offline it gives what this device read last, if anything.
Stream<SubjectProgress> watchSubject({
  required RelayFirebaseConfig config,
  required String subject,
  @visibleForTesting Future<TutorServices> Function()? open,
}) async* {
  final TutorServices s;
  try {
    s = await (open?.call() ?? hostServices(FirebaseConfig.of(config)));
    if (!await s.auth.hasSession() || !await s.e2e.unlock()) return;
  } on Object catch (error) {
    log('no progress of $subject', level: 900, error: error);
    return;
  }
  if (await _read(s.catalog, subject) case final now?) yield now;
  // Passed through, not `await for`: that would hold the listen open until the
  // next change after the host stopped listening.
  yield* s.rev.catalogChanges
      .asyncMap((_) => _read(s.catalog, subject))
      .expand((now) => [?now]);
}

Future<SubjectProgress?> _read(Catalog catalog, String subject) async {
  SubjectData? data;
  try {
    data = await catalog.fetch(subject);
  } on Object catch (error) {
    log('$subject: the kept copy instead', level: 900, error: error);
    data = (await catalog.cached())[subject];
  }
  return data == null ? null : SubjectProgress.of(data);
}
