/// What he does with a plan: a new subject, a comment, an edit, the approval,
/// and what comes after the end.
///
/// A plan changes only while it is a draft, and modules with cards never
/// change. Each request names the `plan_rev` that he saw. No card is written
/// here: the approval marks the modules that wait for theirs.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/plan_maker.dart';
import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_rules.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/web_pages.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

final RegExp _filler = pythonRegExp(
  r'^\s*(?:i(?:\s+want|\s+would\s+like|'
  "['\u2019]"
  r'd\s+like)\s+to\s+(?:learn|know|understand)|teach\s+me|learn)'
  r'(?:\s+about)?\s+',
  ignoreCase: true,
);
// The same in Polish; he may leave out the marks on the letters.
final RegExp _polishFiller = pythonRegExp(
  r'^\s*(?:chc[eę]|chcia[lł]a?bym)\s+(?:si[eę]\s+)?'
  '(?:nauczy[cć]|wiedzie[cć]|zrozumie[cć]|rozumie[cć]|pozna[cć])'
  r'(?:\s+si[eę])?(?:\s+o)?\s+',
  ignoreCase: true,
);
final _onlyMarks = RegExp(r'^[ \t\n.,;:&-]*$');

const _deeper =
    'Go deeper: the learner has mastered every module above. Plan the next, '
    'more advanced round on the same goal.';

/// The id of a subject from his words, none of [taken].
String subjectIdOf(String goal, Set<String> taken) {
  final said = unorm.nfc(goal);
  final bare = withoutAddresses(said);
  final words = _onlyMarks.hasMatch(bare) ? said : bare;
  return slugOf(
    words.replaceFirst(_filler, '').replaceFirst(_polishFiller, ''),
    taken: taken,
    fallback: 'subject',
  );
}

/// The id of the subject that [body] names.
String subjectIn(Json body) => switch (body['subject']) {
  final String id when isSlug(id) => id,
  _ => throw bad('subject must be a subject id'),
};

typedef _Planned = ({String subject, Meta meta, Plan plan});

/// Changes plans.
class PlanRequests {
  /// Of the subjects of [all].
  const new(this.all);

  /// The subjects.
  final Curriculum all;

  /// Makes a subject with the draft of its plan.
  Future<Json> create(Json body) {
    final goal = textField(body, 'text', maxGoal);
    final hidden = all.archived();
    // The id of a failed draft is used again, that of a hidden one never.
    final taken = {
      for (final id in all.subjects.subjects(withArchived: true))
        if (hidden.contains(id) || all.subjects.needMeta(id).status != .failed)
          id,
    };
    return draft(subjectIdOf(goal, taken), goal);
  }

  /// Drafts the plan of [subject], a new one or one that failed.
  Future<Json> draft(String subject, String goal) async {
    final store = all.subjects;
    final meta = Meta(
      title: firstChars(goal, 60),
      goal: goal,
      status: .drafting,
      created: all.clock(),
      rev: store.meta(subject)?.rev ?? 0,
    );
    store.commit(subject, meta);
    final PlanDraft made;
    try {
      made = await draftPlan(all, goal);
    } on RequestError catch (error) {
      meta
        ..status = .failed
        ..error = error.message
        ..errorKind = errorKindOf(error).wire;
      store.commit(subject, meta);
      rethrow;
    }
    if (made.title.isNotEmpty) meta.title = made.title;
    meta.status = .draft;
    store.commit(
      subject,
      meta,
      Change(
        plan: Plan(
          rev: 1,
          isApproved: false,
          notes: made.notes,
          modules: made.modules,
        ),
        cards: const {},
        concepts: const [],
        profile: Profile.drafted(subject, made.profile).toJson(),
      ),
    );
    return {'subject': subject};
  }

  _Planned _open(Json body) {
    final subject = subjectIn(body);
    final meta = all.subjects.needMeta(subject);
    final plan =
        all.subjects.plan(subject) ??
        (throw RequestError(.planConflict, '$subject has no plan yet'));
    return (subject: subject, meta: meta, plan: plan);
  }

  _Planned _openAt(Json body) {
    final found = _open(body);
    if (body['plan_rev'] == found.plan.rev) return found;
    throw RequestError(
      .planConflict,
      'the plan changed (now rev ${found.plan.rev}); reload it',
    );
  }

  _Planned _openDraft(Json body) {
    final found = _openAt(body);
    if (!found.plan.isApproved && found.meta.status == .draft) return found;
    throw const RequestError(
      .planConflict,
      'the plan is approved; only a draft can change',
    );
  }

  static List<Module> _fixedIn(Plan plan) => [
    for (final one in plan.modules)
      if (one.cards > 0 || one.status != .locked) one,
  ];

  Json _write(
    _Planned now,
    List<Module> modules,
    String comment, {
    String notes = '',
  }) {
    final (:subject, :meta, :plan) = now;
    final next = Plan(
      rev: plan.rev + 1,
      isApproved: false,
      notes: notes.isEmpty ? plan.notes : notes,
      modules: modules,
      history: [
        ...plan.history,
        {'rev': plan.rev, 'comment': comment, 'at': all.clock()},
      ],
    );
    all.subjects.commit(subject, meta, Change(plan: next));
    return {'plan_rev': next.rev};
  }

  /// Drafts the plan again after his comment.
  Future<Json> revise(Json body) async {
    final (subject: _, :meta, :plan) = _openDraft(body);
    final comment = textField(body, 'comment', maxNotes);
    final made = await draftPlan(
      all,
      meta.goal,
      fixed: _fixedIn(plan),
      comment: comment,
    );
    // From the files again: the plan may have changed since.
    return _write(_openDraft(body), made.modules, comment, notes: made.notes);
  }

  /// Puts the modules of [body] in the place of those in the draft.
  Json edit(Json body) {
    final now = _openDraft(body);
    final raw = body['modules'];
    if (raw is! List<Object?>) throw bad('modules must be a list');
    final fixed = {for (final one in _fixedIn(now.plan)) one.id: one};
    final edited = [
      for (final one in raw) Module.fromJson(one, isClient: true),
    ];
    final ids = {for (final one in edited) one.id};
    final missing = [...fixed.keys.where((id) => !ids.contains(id))];
    if (missing.isNotEmpty) {
      throw bad('modules with cards cannot be removed: ${reprOf(missing)}');
    }
    final depth = deepestOf(fixed.values, orElse: 0) + 1;
    final modules = [
      for (final one in edited) fixed[one.id] ?? (one..depth = depth),
    ];
    checkModules(modules);
    return _write(now, modules, 'edited by hand');
  }

  /// Approves the draft, or tries the failed modules of a plan again.
  Json approve(Json body) {
    final (:subject, :meta, :plan) = _openAt(body);
    if (!plan.isApproved) {
      plan.isApproved = true;
      meta.status = .active;
    }
    for (final module in plan.modules) {
      if (module.status != .failed) continue;
      module
        ..status = .generating
        ..error = null
        ..errorKind = null;
    }
    advanceStatuses(
      View(subject, plan, all.subjects.cards(subject)),
      all.fold(),
    );
    all.subjects.commit(subject, meta, Change(plan: plan));
    return {};
  }

  _Planned _openCompleted(Json body) {
    final found = _open(body);
    if (!const {'go_deeper', 'review_only'}.contains(body['choice'])) {
      throw bad('choice must be go_deeper or review_only');
    }
    if (found.meta.status == .completed) return found;
    throw bad('${found.subject} is not completed yet');
  }

  /// After the end of a subject: a next round, or only repetitions.
  Future<Json> finish(Json body) async {
    final (:subject, :meta, :plan) = _openCompleted(body);
    if (body['choice'] == 'review_only') {
      meta.status = .reviewOnly;
      all.subjects.commit(subject, meta);
      return {};
    }
    final made = await draftPlan(
      all,
      meta.goal,
      fixed: plan.modules,
      comment: _deeper,
    );
    final now = _openCompleted(body);
    now.meta.status = .draft;
    return _write(now, made.modules, 'go deeper', notes: made.notes);
  }
}
