/// The problem coach as the tutor calls it.
library;

import 'dart:io';

import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/store.dart';

/// The languages of a SQL problem; the first is the default.
const sqlLanguages = ['mysql', 'postgresql'];

/// Those of the others.
const codeLanguages = ['python3', 'javascript', 'typescript'];

/// In the line of the coach when Anki does not run: it wrote a file that is
/// still to be imported.
const noAnki = 'Anki desktop not open';

/// The languages in which a problem of this [kind] is solved.
List<String> languagesOf(String kind) =>
    kind == 'sql' ? sqlLanguages : codeLanguages;

/// The operations that he knows, and the words for their properties.
typedef Toolbox = ({List<Json> entries, Json properties});

/// Calls the rules of the coach. Each throws a [CoachError].
class Coach {
  /// Of [program]. The entries that he confirmed are in [own]: the file of the
  /// coach is in git, and a changed one stops its deploy.
  const new(this.program, this.own);

  /// The program.
  final CoachProgram program;

  /// His own entries.
  final File own;

  Json get _own => {'own': own.path};

  /// The problem of a slug or an address: `slug`, `title`, `difficulty`,
  /// `statement_md`, `starter` and `kind`.
  Future<Json> fetch(String problem) async => {
    'starter': const <String, Object?>{},
    'kind': 'algo',
    ...(await program('fetch', {'problem': problem}))! as Json,
  };

  /// What the coach tells a model about the problem of [statement].
  Future<String> rules(String statement) async =>
      '${await program('prompt', {'statement': statement})}';

  /// Whether [text] has each requirement of [statement]: `pass`, `incomplete`
  /// or `unverified`, and the names of those that are missing.
  Future<(String, List<String>)> check(
    String statement,
    String text,
    AskModel model,
  ) async {
    final got =
        (await program('check', {
              'statement': statement,
              'text': text,
              ..._own,
            }, model))!
            as Json;
    return (
      got['verdict']! as String,
      (got['missing']! as List<Object?>).cast<String>(),
    );
  }

  /// The operations that [reply] names and he did not name in [said].
  Future<List<String>> leaked(String reply, List<String> said) async =>
      ((await program('leaked', {'reply': reply, 'said': said, ..._own}))!
              as List<Object?>)
          .cast();

  /// All entries.
  Future<Toolbox> toolbox() async {
    final box = (await program('toolbox', _own))! as Json;
    return (
      entries: (box['entries']! as List<Object?>).cast<Json>(),
      properties: box['properties']! as Json,
    );
  }

  /// Adds an entry of `name`, `aliases` and `properties` to his own.
  Future<void> add(Json entry) => program('add', {
    for (final key in ['name', 'aliases', 'properties']) key: entry[key],
    ..._own,
  });

  /// Gives [cards] to Anki; what it did, in a line.
  Future<String> deliver(List<Json> cards) async =>
      '${await program('cards', {'cards': cards})}';

  /// Adds an [event] about the problem [slug] to the log of the coach.
  Future<void> log(String slug, String event, Json fields) =>
      program('log', {'slug': slug, 'event': event, 'fields': fields});

  /// Groups of problems.
  Future<List<Object?>> clusters() async =>
      (await program('clusters'))! as List<Object?>;

  /// The problems to try again without help.
  Future<List<Json>> due() async => [
    for (final row in ((await program('due'))! as List<Object?>).cast<Json>())
      {
        'slug': row['slug'],
        'title': row['slug'],
        'due_ms': DateTime.parse('${row['due']}T00:00:00Z')
            .millisecondsSinceEpoch,
      },
  ];
}
