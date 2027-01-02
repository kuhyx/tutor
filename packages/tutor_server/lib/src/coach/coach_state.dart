/// The state of a talk with the coach, and what the app sees of it
/// (`DOCS-contract-coach.md`).
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/coach/gates.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

/// The model that answers, unless the one of this PC stands in.
const coachModel = 'sonnet';

/// How much of a talk is kept.
const mostCoachSaid = 120;
const _mostRecent = 20;

/// The state of a new talk about [problem], which has `slug`, `title`,
/// `difficulty`, `kind`, `statement_md` and `starter`.
Json freshTalk(Json problem, String language, int ms) => {
  ...problem,
  'lang': language,
  'phase': 'gate',
  'gate': <String, Object?>{'tries': 0, 'forced': false, 'open': false},
  'turns': 0,
  'rung': -1,
  'revealed': false,
  'ran_ok': false,
  'failed': false,
  'code_seen': false,
  'confused': 0,
  'last_code': '',
  'last_table': '',
  'belief': '',
  'exit': <String, Object?>{'step': 'explain', 'tries': 0},
  'rungs': <Object?>[],
  'reqs': <Object?>[],
  'thread': <Object?>[],
  'created_ms': ms,
  'updated_ms': ms,
};

/// The state [id] in [files]; a [RequestError] when there is none.
Json needTalk(StateFiles files, String id) =>
    files.read(id) ??
    (throw RequestError(
      .badRequest,
      'unknown coach session ${pythonReprOf(id)}',
    ));

/// The talks in [files] that changed last.
List<Json> recentTalks(StateFiles files) {
  const shown = ['slug', 'title', 'phase', 'updated_ms'];
  final rows = <({Json row, num ms})>[];
  for (final (id, state) in files.all()) {
    if (state['updated_ms'] case final num ms
        when shown.every(state.containsKey)) {
      rows.add((
        row: {'lc_id': id, for (final name in shown) name: state[name]},
        ms: ms,
      ));
    } else {
      files.warn('coach session $id.json is unreadable');
    }
  }
  rows.sort((one, other) => other.ms.compareTo(one.ms));
  return [for (final (:row, ms: _) in rows.take(_mostRecent)) row];
}

/// What a talk holds, by its name in the file.
extension CoachState on Json {
  /// `sql` or `algo`.
  String get kind => this['kind']! as String;

  /// The problem.
  String get statement => this['statement_md']! as String;

  /// The starter code of [language]; empty when it has none.
  String starterOf(String language) =>
      (this['starter']! as Json)[language] as String? ?? '';

  /// What he still owes before he may write code.
  Json get gate => this['gate']! as Json;

  /// How far his explanation is.
  Json get exit => this['exit']! as Json;

  /// Whether he may write code.
  bool get isOpen => gate['open']! as bool;

  /// How many replies he got.
  int get turns => this['turns']! as int;

  /// The highest hint so far; -1 for none.
  int get rung => this['rung']! as int;

  /// Whether [name] is set.
  bool has(String name) => (this[name] ?? false) as bool;

  /// The text under [name].
  String textOf(String name) => this[name]! as String;

  /// What was said.
  List<Json> get thread => (this['thread']! as List<Object?>).cast();

  /// How many replies this problem gets.
  int get budget =>
      turnBudget['${this['difficulty']}'] ?? turnBudget['medium']!;

  /// Adds what was said to the talk.
  void say(String text, {bool isMine = false, bool isNote = false}) =>
      (this['thread']! as List<Object?>).add(<String, Object?>{
        'mine': isMine,
        'md': text,
        if (isNote) 'note': true,
      });
}

/// The `State` of the contract.
Json talkView(Json state) {
  final (gate, exit, belief) = (state.gate, state.exit, state.textOf('belief'));
  return {
    'phase': state['phase'],
    'gate': {
      'kind': gateLabel[state.kind],
      'tries': gate['tries'],
      'max': mostTries,
      'open': gate['open'],
      'forced': gate['forced'],
    },
    'turns': {
      'used': state.turns,
      'budget': state.budget,
      'over': state.turns >= state.budget,
    },
    'rung': state.rung >= 0 ? 'H${state.rung}' : null,
    'revealed': state['revealed'],
    'ran_ok': state['ran_ok'],
    'exit': {
      'step': exit['step'],
      'tries': exit['tries'],
      if (belief.isNotEmpty) 'belief': belief,
    },
  };
}
