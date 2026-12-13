/// `subjects/{subj}/plan` (curriculum §2, worker-written).
library;

import 'package:tutor/model/codes.dart';
import 'package:tutor/model/json.dart';

/// Module status.
enum ModuleStatus {
  /// Requirements not mastered yet.
  locked,

  /// Cards being generated.
  generating,

  /// Cards available.
  ready,

  /// Recall >= 0.8.
  mastered,

  /// Generation failed (see `error`).
  failed;

  /// Parses a wire name.
  static ModuleStatus parse(String s) => byWire(values, s, (v) => v.name);
}

/// One plan module.
class Module {
  /// Creates the record.
  const new({
    required this.id,
    required this.title,
    this.summary = '',
    this.requires = const [],
    this.depth = 1,
    this.prefixes = const [],
    this.status = ModuleStatus.locked,
    this.recall = 0,
    this.cards = 0,
    this.error,
    this.errorKind = ErrorKind.other,
    this.teachable = true,
    this.needs = const [],
    this.waiting = const [],
  });

  /// Parses a module.
  factory fromJson(Object? v) {
    final j = asJson(v, 'module');
    return Module(
      id: str(j, 'id'),
      title: str(j, 'title'),
      summary: strOr(j, 'summary') ?? '',
      requires: strings(j, 'requires'),
      depth: intOr(j, 'depth') ?? 1,
      prefixes: strings(j, 'prefixes'),
      status: ModuleStatus.parse(strOr(j, 'status') ?? 'locked'),
      recall: dblOr(j, 'recall') ?? 0,
      cards: intOr(j, 'cards') ?? 0,
      error: strOr(j, 'error'),
      errorKind: ErrorKind.parse(j['error_kind']),
      teachable: flag(j, 'teachable', fallback: true),
      needs: strings(j, 'needs'),
      waiting: strings(j, 'waiting'),
    );
  }

  /// Module id (slug).
  final String id;

  /// Title.
  final String title;

  /// Summary (<= 300 chars).
  final String summary;

  /// Earlier module ids that must be mastered first.
  final List<String> requires;

  /// Go-deeper round (1 = first plan).
  final int depth;

  /// Card id prefixes (automation id rule).
  final List<String> prefixes;

  /// Status.
  final ModuleStatus status;

  /// Share of good cards.
  final double recall;

  /// Card count.
  final int cards;

  /// Why generation failed.
  final String? error;

  /// What kind of failure [error] is (`error_kind`); unknown = other.
  final ErrorKind errorKind;

  /// Whether the tutor may teach it now: false only on a module of a
  /// LeetCode subject the guard's theory phase does not list (C3, display
  /// only; the worker refuses on its own). Absent = true. Never sent back
  /// ([toJson] is the `plan_edit` body).
  final bool teachable;

  /// What another subject must teach first: `subject` (all of it) or
  /// `subject/module` (curriculum §2).
  final List<String> needs;

  /// The [needs] not met yet (worker-derived): the module stays locked
  /// while any is left. Never sent back.
  final List<String> waiting;

  /// Wire form (empty lists omitted: RTDB stores none).
  Json toJson() => compact({
    'id': id,
    'title': title,
    'summary': summary,
    'requires': requires.isEmpty ? null : requires,
    'depth': depth,
    'prefixes': prefixes.isEmpty ? null : prefixes,
    'needs': needs.isEmpty ? null : needs,
    'status': status.name,
    'recall': recall,
    'cards': cards,
    'error': error,
    'error_kind': errorKind == ErrorKind.other ? null : errorKind.wire,
  });
}

/// A plan revision note.
class PlanChange {
  /// Creates the record.
  const new({required this.rev, required this.comment, required this.at});

  /// Parses an entry.
  factory fromJson(Object? v) {
    final j = asJson(v, 'history');
    return PlanChange(
      rev: integer(j, 'rev'),
      comment: str(j, 'comment'),
      at: integer(j, 'at'),
    );
  }

  /// Revision the comment applied to.
  final int rev;

  /// kuhy's comment.
  final String comment;

  /// When.
  final int at;

  /// Wire form.
  Json toJson() => {'rev': rev, 'comment': comment, 'at': at};
}

/// `subjects/{subj}/plan`.
class Plan {
  /// Creates the record.
  const new({
    required this.rev,
    required this.status,
    this.notes = '',
    this.modules = const [],
    this.history = const [],
  });

  /// Parses `plan`.
  factory fromJson(Json j) => Plan(
    rev: integer(j, 'rev'),
    status: str(j, 'status'),
    notes: strOr(j, 'notes') ?? '',
    modules: listOf(j, 'modules', Module.fromJson),
    history: listOf(j, 'history', PlanChange.fromJson),
  );

  /// Plan revision (every plan op carries it; mismatch = `plan_conflict`).
  final int rev;

  /// `draft` or `approved`.
  final String status;

  /// Why this order.
  final String notes;

  /// Modules in teaching order.
  final List<Module> modules;

  /// Revision comments.
  final List<PlanChange> history;

  /// Wire form.
  Json toJson() => compact({
    'rev': rev,
    'status': status,
    'notes': notes.isEmpty ? null : notes,
    'modules': modules.isEmpty ? null : [for (final m in modules) m.toJson()],
    'history': history.isEmpty ? null : [for (final h in history) h.toJson()],
  });
}
