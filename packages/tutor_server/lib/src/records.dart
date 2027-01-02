/// The files of a subject as objects: `DOCS-contract-curriculum.md`.
///
/// Each `fromJson` checks types, ids and lengths, and throws a [RequestError]
/// for what is wrong; a key that is not known is left out.
library;

import 'dart:convert';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// The longest title of a subject or a module.
const maxTitle = 120;

/// The longest summary of a module.
const maxSummary = 300;

/// The longest notes of a plan.
const maxNotes = 600;

/// The longest goal of a subject.
const maxGoal = 2000;

/// The most bytes of a card without its drawing.
const maxCardBytes = 2000;

/// The fewest modules of a plan.
const minModules = 3;

/// The most modules of a plan.
const maxModules = 12;

/// A request that is wrong, for the reason [message].
RequestError bad(String message) => RequestError(.badRequest, message);

/// `raw[key]` without the space around it, [limit] characters at most.
String textField(Json raw, String key, int limit, {bool mayBeEmpty = false}) {
  final value = raw.containsKey(key) ? raw[key] : '';
  final text = value is String ? pythonStrip(value) : null;
  if (text == null || lengthOf(text) > limit) {
    throw bad('$key must be a string of at most $limit characters');
  }
  if (!mayBeEmpty && text.isEmpty) throw bad('$key must not be empty');
  return text;
}

/// The code of a card: only the space at its end goes.
String codeField(Object? value) => switch (value) {
  null => '',
  final String text => pythonStrip('|$text').substring(1),
  _ => throw bad('code must be a string'),
};

List<String> _distinct(
  Object? raw,
  String what,
  String kinds,
  bool Function(Object?) isOne,
) {
  if (raw is! List<Object?> || !raw.every(isOne)) {
    throw bad('$what must be a list of $kinds');
  }
  if (raw.toSet().length != raw.length) throw bad('$what has duplicates');
  return raw.cast<String>().toList();
}

bool _isId(Object? value) => value is String && isSlug(value);

/// Ids, each one once.
List<String> idList(Object? raw, String what) =>
    _distinct(raw, what, 'ids', _isId);

/// `subject` or `subject/module`, each one once.
List<String> refList(Object? raw, String what) => _distinct(
  raw,
  what,
  'subject or subject/module ids',
  (ref) =>
      ref is String &&
      '/'.allMatches(ref).length <= 1 &&
      ref.split('/').every(isSlug),
);

int _whole(Json raw, String key, [int otherwise = 0]) =>
    switch (raw.containsKey(key) ? raw[key] : otherwise) {
      final int value => value,
      _ => throw bad('$key must be an integer'),
    };

String? _textOrNull(Object? value) => value is String ? value : null;

/// Older records have none; a word that is not known is `other`.
String? _errorKind(Json raw) => switch (raw['error_kind']) {
  null => null,
  final word => ErrorKind.parse(word).wire,
};

T _wordOf<T extends Enum>(
  List<T> values,
  String Function(T) word,
  Object? said,
  String what,
) =>
    values.where((value) => word(value) == said).firstOrNull ??
    (throw bad('unknown $what status ${reprOf(said)}'));

/// How far a subject is.
enum SubjectStatus {
  /// Claude writes the plan.
  drafting('drafting'),

  /// He has not approved the plan.
  draft('draft'),

  /// He learns it.
  active('active'),

  /// Every module is mastered.
  completed('completed'),

  /// Only its reviews go on.
  reviewOnly('review_only'),

  /// There is no plan.
  failed('failed');

  new(this.word);

  /// The word in the file.
  final String word;
}

/// How far a module is.
enum ModuleStatus {
  /// Another one comes first.
  locked,

  /// Its cards are being written.
  generating,

  /// He learns it.
  ready,

  /// Each card of it was known once.
  mastered,

  /// Its cards could not be written.
  failed;

  /// Whether its cards are there to learn.
  bool get isOpen => this == ready || this == mastered;
}

/// `meta.json`.
class Meta {
  /// A new subject.
  new({
    required this.title,
    required this.goal,
    required this.status,
    required this.created,
    this.planRev = 0,
    this.rev = 0,
    this.origin = 'generated',
    this.error,
    this.errorKind,
  });

  /// What the file holds.
  factory fromJson(Json raw) {
    final status = _wordOf(
      SubjectStatus.values,
      (status) => status.word,
      raw['status'],
      'subject',
    );
    return Meta(
      title: textField(raw, 'title', maxTitle),
      goal: textField(raw, 'goal', maxGoal),
      status: status,
      created: _whole(raw, 'created'),
      planRev: _whole(raw, 'plan_rev'),
      rev: _whole(raw, 'rev'),
      origin: raw.containsKey('origin')
          ? pythonStrOf(raw['origin'])
          : 'generated',
      error: _textOrNull(raw['error']),
      errorKind: _errorKind(raw),
    );
  }

  /// What he sees.
  String title;

  /// What he wants to know.
  String goal;

  /// How far it is.
  SubjectStatus status;

  /// When it was made, in ms.
  int created;

  /// The `rev` of its plan.
  int planRev;

  /// Goes up with each change.
  int rev;

  /// Who made it: `seed`, `generated` or `edited`.
  String origin;

  /// Why it failed.
  String? error;

  /// The cause of [error], an [ErrorKind].
  String? errorKind;

  /// As in the file.
  Json toJson() => {
    'title': title,
    'goal': goal,
    'status': status.word,
    'created': created,
    'plan_rev': planRev,
    'rev': rev,
    'origin': origin,
    'error': error,
    'error_kind': ?errorKind,
  };
}

/// A module of a plan.
class Module {
  /// A new one.
  new({
    required this.id,
    required this.title,
    this.summary = '',
    this.requires = const [],
    this.depth = 1,
    this.prefixes = const [],
    this.status = .locked,
    this.recall = 0,
    this.cards = 0,
    this.error,
    this.errorKind,
    this.isPregenerated = false,
    this.needs = const [],
    this.waiting = const [],
  });

  /// What the file holds. From the app ([isClient]) only what he may edit.
  factory fromJson(Object? raw, {bool isClient = false}) {
    if (raw is! Json || !_isId(raw['id'])) {
      throw bad(
        'a module needs a valid id (a-z, 0-9, ąćęłńóśźż and -; <=48 '
        'characters)',
      );
    }
    final prefixes = raw.containsKey('prefixes')
        ? raw['prefixes']
        : const <Object?>[];
    if (prefixes is! List<Object?> ||
        !prefixes.every((one) => one is String && one.isNotEmpty)) {
      throw bad('prefixes must be a list of strings');
    }
    Object? list(String key) =>
        raw.containsKey(key) ? raw[key] : const <Object?>[];
    final depth = _whole(raw, 'depth', 1);
    final module = Module(
      id: raw['id']! as String,
      title: textField(raw, 'title', maxTitle),
      summary: textField(raw, 'summary', maxSummary, mayBeEmpty: true),
      requires: idList(list('requires'), 'requires'),
      depth: depth < 1 ? 1 : depth,
      prefixes: prefixes.cast<String>().toList(),
      needs: refList(list('needs'), 'needs'),
    );
    if (isClient) return module;
    return module
      ..status = _wordOf(
        ModuleStatus.values,
        (status) => status.name,
        raw.containsKey('status') ? raw['status'] : 'locked',
        'module',
      )
      ..recall = switch (raw.containsKey('recall') ? raw['recall'] : 0) {
        final num share => share.toDouble(),
        _ => throw bad('recall must be a number'),
      }
      ..cards = _whole(raw, 'cards')
      ..error = _textOrNull(raw['error'])
      ..errorKind = _errorKind(raw)
      ..isPregenerated = raw['pregenerated'] == true
      ..waiting = refList(list('waiting'), 'waiting');
  }

  /// Its id in the plan.
  String id;

  /// What he sees.
  String title;

  /// What it teaches.
  String summary;

  /// The modules of this plan that come first.
  List<String> requires;

  /// How deep it goes.
  int depth;

  /// How the ids of its cards start.
  List<String> prefixes;

  /// How far it is.
  ModuleStatus status;

  /// The share of its cards that he knows; only shown.
  double recall;

  /// How many cards it has.
  int cards;

  /// Why it failed.
  String? error;

  /// The cause of [error], an [ErrorKind].
  String? errorKind;

  /// Its cards were written ahead and are not open yet.
  bool isPregenerated;

  /// What another subject teaches first: `subject/module` or `subject`.
  List<String> needs;

  /// Those of [needs] that are not taught yet.
  List<String> waiting;

  /// As in the file: what is not set is left out, as in older plans.
  Json toJson() => {
    'id': id,
    'title': title,
    'summary': summary,
    'requires': requires,
    'depth': depth,
    'prefixes': prefixes,
    'status': status.name,
    'recall': recall,
    'cards': cards,
    'error': error,
    'error_kind': ?errorKind,
    if (isPregenerated) 'pregenerated': true,
    if (needs.isNotEmpty) 'needs': needs,
    if (waiting.isNotEmpty) 'waiting': waiting,
  };
}

/// `plan.json`.
class Plan {
  /// A new one.
  new({
    required this.rev,
    required this.isApproved,
    required this.notes,
    required this.modules,
    this.history = const [],
  });

  /// What the file holds.
  factory fromJson(Json raw) {
    final modules = raw['modules'];
    final history = raw.containsKey('history')
        ? raw['history']
        : const <Object?>[];
    if (modules is! List<Object?> || history is! List<Object?>) {
      throw bad('plan needs a modules list');
    }
    return Plan(
      rev: _whole(raw, 'rev'),
      isApproved: raw['status'] == 'approved',
      notes: textField(raw, 'notes', maxNotes, mayBeEmpty: true),
      modules: [for (final one in modules) Module.fromJson(one)],
      history: [...history.whereType<Json>()],
    );
  }

  /// Goes up with each change of it.
  int rev;

  /// He said yes to it.
  bool isApproved;

  /// What the plan leaves out, and why.
  String notes;

  /// In the order of teaching.
  List<Module> modules;

  /// The older ones.
  List<Json> history;

  /// The module [id].
  Module? module(String id) =>
      modules.where((module) => module.id == id).firstOrNull;

  /// Approved, and every module is mastered.
  bool get isCompleted =>
      isApproved && modules.every((module) => module.status == .mastered);

  /// As in the file.
  Json toJson() => {
    'rev': rev,
    'status': isApproved ? 'approved' : 'draft',
    'notes': notes,
    'modules': [for (final module in modules) module.toJson()],
    'history': history,
  };
}

/// How many bytes [value] has as JSON.
int jsonBytes(Object? value) =>
    utf8.encode(pythonJsonEncode(value, ascii: false)).length;
