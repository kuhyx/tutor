/// Makes one subject of a few: their parts in, its parts out. Nothing is
/// written here.
///
/// The modules follow each other by the age of their subjects, each with its
/// id, status and cards as it was. So each module that requires none is open,
/// as after one approval of them all. The ids of the cards, their paths and the
/// concepts stay, so nothing that names an id moves.
///
/// A module keeps the pages of its own subject (`pinned.json`), as one goal
/// cannot hold the addresses of six. What the profiles say differently is
/// joined, or becomes the words of a new profile.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/merge_absorb.dart';
import 'package:tutor_server/src/profile.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/web_pages.dart';

const _pathsFile = 'paths.json';
const _coverageFile = 'coverage.json';

/// Each file that the folder of a subject may hold; another one refuses.
const Set<String> _files = {
  'meta.json', 'plan.json', 'cards.json', 'concepts.json', 'profile.json', //
  _pathsFile, _coverageFile, pinsFile,
};
const _joined = {'domain': '; ', 'background': '; ', 'concepts': ', '};

/// The files of one subject, as objects.
class SubjectParts {
  /// Of [subject].
  const new({
    required this.subject,
    required this.meta,
    required this.plan,
    required this.cards,
    required this.concepts,
    required this.profile,
    required this.paths,
    required this.pins,
    required this.coverage,
  });

  /// Those of [subject] in [store]; refuses one that cannot be merged.
  factory read(SubjectStore store, String subject) {
    final meta = store.needMeta(subject);
    final plan = store.plan(subject);
    if (plan == null) throw bad('$subject has no plan yet');
    final folder = store.folder(subject);
    final extra = [
      for (final entry in folder.listSync())
        if (entry.path.split('/').last case final name
            when !_files.contains(name))
          name,
    ]..sort(compareByCodePoint);
    if (extra.isNotEmpty) {
      throw bad('$subject holds files merge does not know: ${reprOf(extra)}');
    }
    final Profile profile;
    try {
      profile = switch (store.profile(subject)) {
        final Json raw when raw.isNotEmpty => Profile.of(raw),
        _ => Profile.drafted(subject, const {}),
      };
    } on FormatException catch (error) {
      throw bad('$subject: ${error.message}');
    }
    Json table(String name) => switch (readJson(File('${folder.path}/$name'))) {
      final Json all => all,
      _ => const {},
    };
    return SubjectParts(
      subject: subject,
      meta: meta,
      plan: plan,
      cards: store.cards(subject),
      concepts: store.concepts(subject),
      profile: profile,
      paths: table(_pathsFile),
      pins: {
        for (final MapEntry(:key, :value) in table(pinsFile).entries)
          if (value is List<Object?>) key: value,
      },
      coverage: table(_coverageFile),
    );
  }

  /// Its id.
  final String subject;

  /// `meta.json`.
  final Meta meta;

  /// `plan.json`.
  final Plan plan;

  /// `cards.json`.
  final Map<String, CardRecord> cards;

  /// `concepts.json`.
  final List<Json> concepts;

  /// `profile.json`.
  final Profile profile;

  /// How to question him about each card.
  final Json paths;

  /// The pages of each module.
  final Map<String, List<Object?>> pins;

  /// The report of each module on what its cards leave out.
  final Json coverage;

  /// This one with other parts.
  SubjectParts copy({
    Meta? meta,
    Plan? plan,
    Map<String, CardRecord>? cards,
    List<Json>? concepts,
    Json? paths,
  }) => SubjectParts(
    subject: subject,
    meta: meta ?? this.meta,
    plan: plan ?? this.plan,
    cards: cards ?? this.cards,
    concepts: concepts ?? this.concepts,
    profile: profile,
    paths: paths ?? this.paths,
    pins: pins,
    coverage: coverage,
  );

  /// What each file holds; `meta.json` is last: without it there is no subject.
  Map<String, Object?> files() => {
    'plan.json': planJson(plan),
    'cards.json': {
      for (final (id, card) in inPlanOrder(cards, plan)) id: card.toJson(),
    },
    'concepts.json': concepts,
    'profile.json': profile.toJson(),
    _pathsFile: paths,
    if (pins.isNotEmpty) pinsFile: pins,
    if (coverage.isNotEmpty) _coverageFile: coverage,
    'meta.json': meta.toJson(),
  };

  /// Writes each file into [folder].
  void write(Directory folder) {
    for (final MapEntry(key: name, value: data) in files().entries) {
      writeJson(File('${folder.path}/$name'), data);
    }
  }
}

/// Another object with what [module] holds.
Module copyOfModule(Module module) => Module.fromJson(module.toJson());

/// [plan] with [modules].
Plan copyOfPlan(Plan plan, List<Module> modules) => Plan(
  rev: plan.rev,
  isApproved: plan.isApproved,
  notes: plan.notes,
  modules: modules,
  history: plan.history,
);

/// Takes only whole subjects at rest, with no id of a module or card in two.
void _check(List<SubjectParts> parts) {
  if ({for (final part in parts) part.subject}.length < 2) {
    throw bad('merge needs at least two different subjects');
  }
  final modules = <String>{};
  final cards = <String>{};
  for (final part in parts) {
    final SubjectParts(:subject, :meta, :plan) = part;
    if (meta.status != .active || !plan.isApproved) {
      final state = plan.isApproved ? 'approved' : 'draft';
      throw bad(
        '$subject is ${meta.status.word} with a $state plan; only active '
        'subjects with an approved plan merge',
      );
    }
    for (final module in plan.modules) {
      if (module.status == .generating) {
        throw bad('$subject/${module.id} is generating; wait for its cards');
      }
      if (!modules.add(module.id)) {
        throw bad('module id ${reprOf(module.id)} is in two subjects');
      }
    }
    final twice = [...part.cards.keys.where(cards.contains)]
      ..sort(compareByCodePoint);
    if (twice.isNotEmpty) {
      throw bad('card ids ${reprOf(twice)} are in two subjects');
    }
    cards.addAll(part.cards.keys);
  }
}

/// [parts] by age, then by id.
///
/// One that another of them needs comes before it, as the plan is the order of
/// teaching. Two that need each other stay in the order of their age.
List<SubjectParts> byAge(List<SubjectParts> parts) {
  final left = [...parts]
    ..sort((one, other) {
      final order = one.meta.created.compareTo(other.meta.created);
      return order != 0
          ? order
          : compareByCodePoint(one.subject, other.subject);
    });
  bool isFree(SubjectParts part) {
    final needed = {
      for (final module in part.plan.modules)
        for (final ref in module.needs) ref.split('/').first,
    }..remove(part.subject);
    return !left.any((other) => needed.contains(other.subject));
  }

  final out = <SubjectParts>[];
  while (left.isNotEmpty) {
    final next = left.firstWhere(isFree, orElse: () => left.first);
    out.add(next);
    left.removeWhere((part) => part.subject == next.subject);
  }
  return out;
}

/// The title and those of [parts]; no address, as `pinned.json` has them.
String usualGoal(String title, List<SubjectParts> parts) =>
    '$title: ${byAge(parts).map((part) => part.meta.title).join('; ')}';

/// Why this order; the notes of each subject stay in the backup.
String _notes(List<SubjectParts> parts, int now) {
  final day = DateTime.fromMillisecondsSinceEpoch(now);
  String two(int number) => '$number'.padLeft(2, '0');
  final said = [
    for (final part in parts)
      '${part.meta.title} (${part.plan.modules.length})',
  ].join('; ');
  final text =
      'Merged on ${day.year}-${two(day.month)}-${two(day.day)} from '
      '${parts.length} subjects, each in its own order: $said';
  return lengthOf(text) <= maxNotes
      ? text
      : '${firstChars(text, maxNotes - 3)}...';
}

/// What all say the same stays; the rest is joined, or the usual words.
Profile _profile(String subject, List<SubjectParts> parts) {
  final diagrams = parts.any((part) => part.profile.diagrams);
  final usual = Profile.drafted(subject, {'electrical': diagrams}).slots;
  String slot(String name) {
    final said = {for (final part in parts) part.profile.slots[name]!};
    return switch (_joined[name]) {
      _ when said.length == 1 => said.single,
      final glue? => firstChars(
        said.where((text) => text.isNotEmpty).join(glue),
        maxSlot,
      ),
      null => usual[name]!,
    };
  }

  return Profile(
    subject: subject,
    diagrams: diagrams,
    slots: {for (final name in profileSlots) name: slot(name)},
  );
}

/// The pages of each module of [part]: its own ones, else those of the goal.
Map<String, List<Object?>> _pins(SubjectParts part) {
  final ofGoal = pinnedIn(part.meta.goal);
  return {
    for (final Module(:id) in part.plan.modules)
      if (part.pins[id] case final own? when own.isNotEmpty)
        id: own
      else if (ofGoal.isNotEmpty)
        id: ofGoal,
  };
}

/// The subject [into] of all [sources], made at [now] in ms; refuses what
/// cannot be built.
SubjectParts mergedSubject(
  List<SubjectParts> sources, {
  required String into,
  required String title,
  required String goal,
  required int now,
}) {
  if (!isSlug(into)) throw bad('bad subject id ${reprOf(into)}');
  _check(sources);
  if (pinnedIn(goal).isNotEmpty) {
    throw bad(
      'the goal must name no URL: each module keeps its pages in pinned.json',
    );
  }
  final parts = linked(byAge(sources), into);
  final plan = Plan(
    rev: 1,
    isApproved: true,
    notes: _notes(parts, now),
    modules: [for (final part in parts) ...part.plan.modules],
  );
  final meta = Meta(
    title: title,
    goal: goal,
    status: .active,
    created: parts.first.meta.created,
    planRev: plan.rev,
    rev: 1,
  );
  final concepts = [
    for (final part in parts)
      for (final one in part.concepts)
        (one['at'] is int ? one['at']! as int : 0, one),
  ];
  // Checked as a stored one is: the lengths, and the bytes of the plan.
  final checked = Meta.fromJson(meta.toJson());
  planJson(plan);
  return SubjectParts(
    subject: into,
    meta: checked,
    plan: plan,
    cards: {for (final part in parts) ...part.cards},
    concepts: [
      for (final (_, _, one)
          in [for (final (at, (time, one)) in concepts.indexed) (time, at, one)]
            ..sort((one, other) {
              final order = one.$1.compareTo(other.$1);
              return order != 0 ? order : one.$2.compareTo(other.$2);
            }))
        one,
    ],
    profile: _profile(into, parts),
    paths: {for (final part in parts) ...part.paths},
    pins: {for (final part in parts) ..._pins(part)},
    coverage: {for (final part in parts) ...part.coverage},
  );
}

/// [merged] as the next version of [survivor], whose id it has.
SubjectParts asNextOf(SubjectParts survivor, SubjectParts merged) {
  final plan = copyOfPlan(merged.plan, merged.plan.modules)
    ..rev = survivor.plan.rev + 1
    ..history = survivor.plan.history;
  planJson(plan); // the bytes, now with the history
  return merged.copy(
    plan: plan,
    meta: Meta.fromJson(survivor.meta.toJson())
      ..title = merged.meta.title
      ..goal = merged.meta.goal
      ..planRev = plan.rev
      ..rev = survivor.meta.rev + 1,
  );
}

/// What [merged] will hold, and what comes from each of [parts].
List<String> mergeSummary(SubjectParts merged, List<SubjectParts> parts) {
  final SubjectParts(:subject, :meta, :plan) = merged;
  final counts = [
    '${plan.modules.length} modules', '${merged.cards.length} cards', //
    '${merged.paths.length} paths', '${merged.concepts.length} concepts',
    '${merged.pins.length} modules pinned',
    'plan ${jsonBytes(planJson(plan))} bytes',
  ].join(', ');
  return [
    'merged subject ${reprOf(subject)}: ${reprOf(meta.title)}',
    '  goal: ${meta.goal}',
    '  notes: ${plan.notes}',
    '  $counts',
    for (final part in byAge(parts)) ...[
      '  from ${part.subject} (${reprOf(part.meta.title)}):',
      for (final module in part.plan.modules)
        [
          '    ${module.id}: ${module.status.name}, ',
          part.cards.values.where((card) => card.module == module.id).length,
          ' cards',
          if (module.requires.isNotEmpty)
            ' requires ${reprOf(module.requires)}',
        ].join(),
    ],
    '  profile domain: ${merged.profile.slots['domain']}',
  ];
}
