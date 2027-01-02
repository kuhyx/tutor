/// The files of the subjects, `subjects/{subject}/`: `meta.json`, `plan.json`,
/// `cards.json`, `concepts.json` and `profile.json`.
///
/// Each file is replaced in one step. `meta.json` comes last, with a `rev` one
/// higher, and tells the relay to publish the subject again. Nothing here is
/// async, so no other request comes between a read and the write after it.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/parsed_file.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';

/// The most bytes of a plan: six merged plans of ten modules have 26 KB.
const maxPlanBytes = 48000;

/// What a commit writes; what is null stays.
class Change {
  /// The parts that changed.
  const new({this.plan, this.cards, this.concepts, this.profile});

  /// The plan.
  final Plan? plan;

  /// Every card.
  final Map<String, CardRecord>? cards;

  /// Every concept.
  final List<Json>? concepts;

  /// The teaching profile.
  final Json? profile;
}

/// [plan] as in the file; refuses one over [maxPlanBytes].
Json planJson(Plan plan) {
  final json = plan.toJson();
  if (jsonBytes(json) > maxPlanBytes) {
    throw bad('plan is over $maxPlanBytes bytes');
  }
  return json;
}

/// Replaces [file] with [data] in one step.
void writeJson(File file, Object? data) {
  final folder = file.parent..createSync(recursive: true);
  final name = file.uri.pathSegments.last;
  File('${folder.path}/.$name.tmp')
    ..writeAsStringSync('${pythonJsonEncode(data, ascii: false, indent: 1)}\n')
    ..renameSync(file.path);
}

/// What [file] holds; null when it is not there.
Object? readJson(File file) =>
    file.existsSync() ? pythonJsonDecodeBytes(file.readAsBytesSync()) : null;

// Each card is made anew from it, as a caller may change a card.
final _cardFiles = ParsedFiles<Object?>(pythonJsonDecodeBytes);

/// Reads and writes the subjects.
class SubjectStore {
  /// In the data folder [root]; [warn] gets each broken line of the log.
  new(this.root, {required this.warn});

  /// The data folder.
  final Directory root;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  Directory get _base => Directory('${root.path}/subjects');

  /// The folder of [subject]. A bad id never becomes a path.
  Directory folder(String subject) => isSlug(subject)
      ? Directory('${_base.path}/$subject')
      : throw bad('bad subject id ${reprOf(subject)}');

  File _file(String subject, String name) =>
      File('${folder(subject).path}/$name.json');

  /// Every subject, sorted. An archived one keeps its files but is left out,
  /// so that nothing teaches or publishes it; [withArchived] gives it too.
  List<String> subjects({bool withArchived = false}) {
    if (!_base.existsSync()) return [];
    final hidden = withArchived
        ? const <String>{}
        : archivedSubjects(LearningLog(root, warn: warn).read());
    return [
      for (final entry in _base.listSync())
        if (entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty)
            case final name
            when isSlug(name) &&
                !hidden.contains(name) &&
                File('${entry.path}/meta.json').existsSync())
          name,
    ]..sort(compareByCodePoint);
  }

  /// The meta; null when there is no such subject.
  Meta? meta(String subject) => switch (readJson(_file(subject, 'meta'))) {
    final Json raw => Meta.fromJson(raw),
    _ => null,
  };

  /// The meta, or an error for kuhy.
  Meta needMeta(String subject) =>
      meta(subject) ?? (throw bad('unknown subject ${reprOf(subject)}'));

  /// The plan; null before there is one.
  Plan? plan(String subject) => switch (readJson(_file(subject, 'plan'))) {
    final Json raw => Plan.fromJson(raw),
    _ => null,
  };

  /// The cards by id, in the order of the plan.
  Map<String, CardRecord> cards(String subject) =>
      switch (_cardsJson(_file(subject, 'cards'))) {
        final Json all => {
          for (final MapEntry(key: id, value: raw) in all.entries)
            if (raw is Json && isSlug(id)) id: CardRecord.fromJson(raw),
        },
        _ => {},
      };

  static Object? _cardsJson(File file) =>
      file.existsSync() ? _cardFiles.read(file) : null;

  /// What he has understood: `name`, `at`, `card`, `session`; oldest first.
  List<Json> concepts(String subject) =>
      switch (readJson(_file(subject, 'concepts'))) {
        final List<Object?> all => [...all.whereType<Json>()],
        _ => [],
      };

  /// The stored teaching profile.
  Json? profile(String subject) =>
      switch (readJson(_file(subject, 'profile'))) {
        final Json raw => raw,
        _ => null,
      };

  /// Writes [change], then [meta] with its `rev` one higher.
  void commit(String subject, Meta meta, [Change change = const Change()]) {
    if (change.plan case final plan?) {
      final json = planJson(plan);
      meta.planRev = plan.rev;
      writeJson(_file(subject, 'plan'), json);
    }
    if (change.cards case final cards?) {
      final order = change.plan ?? plan(subject);
      writeJson(_file(subject, 'cards'), _ordered(cards, order));
    }
    if (change.concepts case final concepts?) {
      writeJson(_file(subject, 'concepts'), concepts);
    }
    if (change.profile case final profile?) {
      writeJson(_file(subject, 'profile'), profile);
    }
    meta.rev++;
    writeJson(_file(subject, 'meta'), meta.toJson());
  }

  static Json _ordered(Map<String, CardRecord> cards, Plan? plan) => {
    for (final (id, card) in inPlanOrder(cards, plan)) id: card.toJson(),
  };
}

/// [cards] by their module in [plan], then by their place in it. Those of a
/// module that is gone come last, and equal ones stay as they are.
List<(String, CardRecord)> inPlanOrder(
  Map<String, CardRecord> cards,
  Plan? plan,
) {
  final modules = [...?plan?.modules.map((module) => module.id)];
  final rows =
      [
        for (final (at, MapEntry(key: id, value: card))
            in cards.entries.indexed)
          (_rank(modules, card.module), card.order, at, id, card),
      ]..sort((one, other) {
        final byModule = one.$1.compareTo(other.$1);
        if (byModule != 0) return byModule;
        final byOrder = one.$2.compareTo(other.$2);
        return byOrder != 0 ? byOrder : one.$3.compareTo(other.$3);
      });
  return [for (final (_, _, _, id, card) in rows) (id, card)];
}

int _rank(List<String> modules, String module) {
  final at = modules.indexOf(module);
  return at < 0 ? modules.length : at;
}
