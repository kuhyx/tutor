/// The request `lc_cards`: after a problem, cards for the operations that it
/// needed, for the reviews here and in Anki.
library;

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_core/tutor_core.dart' show casefold;
import 'package:tutor_server/src/card_editor.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/coach/coach_prompt.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/relay/coach_request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

const _subject = 'leetcode-toolbox';
const _module = 'toolbox';
const _host = 'https://toolbox.leetcode-coach.invalid';

/// Serves `lc_cards`.
class CoachCardsHandler {
  /// With the operations of [coach].
  const new(this.coach, this.projects);

  /// The coach.
  final Coach coach;

  /// The focus projects.
  final FocusProjects projects;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {'lc_cards': _cards};

  Future<Json> _cards(RequestContext context) async {
    final request = CoachRequest(context, coach, projects);
    final state = request.state;
    if (state['phase'] != 'done') {
      throw const RequestError(
        .badRequest,
        'finish the exit explanation first',
      );
    }
    final confirmed = (request.body['confirm']! as List<Object?>).cast<Json>();
    final (:entries, :proposals, :refused) = confirmed.isEmpty
        ? await _propose(request, state)
        : await _confirm(request, confirmed);
    final rows = await _add(context.engine.all, entries);
    final anki = await _deliver(request, entries);
    await request.talk.log(state, 'postmortem', {'cards': rows.length});
    await request.beat();
    final added = rows.where((row) => row.has('new')).length;
    return {
      'state': talkView(state),
      'cards': rows,
      'proposals': proposals,
      'refused': refused,
      'fsrs': {'added': added, 'existing': rows.length - added},
      'anki': anki,
    };
  }

  /// The operations that the problem needed, as a model sees it. The local one
  /// may do so too: only what the coach knows gets a card, and a proposal is
  /// kept only once he confirms it.
  Future<_Found> _propose(CoachRequest request, Json state) async {
    final box = await coach.toolbox();
    final (raw, _) = await request.talk.model(
      await request.talk.rulesOf(state),
      '$cardsAsk\n\nProblem:\n${state.statement}\n\n'
      "kuhy's requirement lists: ${pythonJsonEncode(state['reqs'])}\n"
      "kuhy's code:\n${state['last_code']}\n\n"
      'Toolbox: ${pythonJsonEncode(box.entries)}\n'
      'Property vocabulary: ${pythonJsonEncode(box.properties)}',
      cardsForm,
    );
    final taken = {
      for (final entry in box.entries)
        for (final name in _names(entry)) casefold(name),
    };
    return (
      entries: _known(box, [
        for (final name in raw['entries'] as List<Object?>? ?? const [])
          pythonStrOf(name),
      ]),
      proposals: [
        for (final one in _jsonList(raw['proposals']))
          if (one['properties'] case final List<Object?> properties
              when properties.isNotEmpty &&
                  properties.every(box.properties.containsKey) &&
                  !taken.contains(casefold(pythonStrOf(one['name']))))
            {
              for (final key in const ['name', 'aliases', 'properties'])
                key: one[key],
            },
      ],
      refused: const <Json>[],
    );
  }

  /// Adds those that he confirmed to his own operations.
  Future<_Found> _confirm(CoachRequest request, List<Json> confirmed) async {
    final (names, refused) = (<String>[], <Json>[]);
    for (final entry in confirmed) {
      final name = entry.textOf('name');
      try {
        await coach.add(entry);
        names.add(name);
      } on CoachError catch (error) {
        if (error.fault != .value) rethrow;
        request.warn('toolbox entry ${pythonReprOf(name)} refused: $error');
        refused.add({'name': name, 'reason': error.message});
      }
    }
    return (
      entries: _known(await coach.toolbox(), names),
      proposals: const <Json>[],
      refused: refused,
    );
  }

  Future<Json> _deliver(CoachRequest request, List<Json> entries) async {
    if (entries.isEmpty) return {'delivered': false, 'line': 'no cards'};
    try {
      final line = await coach.deliver([
        for (final entry in entries) _sides(entry),
      ]);
      return {'delivered': !line.contains(noAnki), 'line': line};
    } on CoachError catch (error) {
      request.warn('Anki delivery failed: $error');
      return {'delivered': false, 'line': error.message};
    }
  }
}

typedef _Found = ({
  List<Json> entries,
  List<Json> proposals,
  List<Json> refused,
});

List<Json> _jsonList(Object? raw) =>
    (raw as List<Object?>? ?? const []).cast<Json>();

List<String> _names(Json entry) => [
  entry.textOf('name'),
  ...(entry['aliases']! as List<Object?>).cast(),
];

/// The entries of [box] under [names], each once.
List<Json> _known(Toolbox box, List<String> names) {
  final byName = {
    for (final entry in box.entries)
      for (final name in _names(entry)) plainOf(name): entry,
  };
  return [
    ...{for (final name in names) ?byName[plainOf(name)]},
  ];
}

Json _sides(Json entry) => {
  'front': 'Toolbox: ${(entry['properties']! as List<Object?>).join(', ')}?',
  'back': entry['name'],
};

/// The card of each entry, which is made if the subject has none.
Future<List<Json>> _add(Curriculum all, List<Json> entries) async {
  _ensureSubject(all);
  final have = {
    for (final MapEntry(:key, :value) in all.subjects.cards(_subject).entries)
      value.front: key,
  };
  final rows = <Json>[];
  for (final entry in entries) {
    final sides = _sides(entry);
    final (name, front) = (entry.textOf('name'), sides.textOf('front'));
    final properties = (entry['properties']! as List<Object?>).join('; ');
    final url = '$_host/${splitWords(name.toLowerCase()).join('-')}';
    all.sources.seedText(
      url,
      'In the toolbox, the operation $name has these properties: $properties.',
    );
    final isNew = !have.containsKey(front);
    if (isNew) {
      final (id, _) = await CardEditor(all).add(
        _subject,
        CardDraft(
          topic: _module,
          front: front,
          back: name,
          source: url,
          quote: 'toolbox operation $name properties $properties',
          isBuilt: true,
        ),
      );
      have[front] = id;
    }
    rows.add({'id': have[front], ...sides, 'new': isNew});
  }
  return rows;
}

void _ensureSubject(Curriculum all) {
  if (all.subjects.meta(_subject) != null) return;
  all.subjects.commit(
    _subject,
    Meta(
      title: 'LeetCode toolbox',
      goal: "Property to operation cards from the LeetCode coach's toolbox.",
      status: .active,
      created: all.clock(),
    ),
    Change(
      plan: Plan(
        rev: 1,
        isApproved: true,
        notes: '',
        modules: [
          Module(
            id: _module,
            title: 'Toolbox',
            summary: 'Which operation has these properties.',
            status: .ready,
          ),
        ],
      ),
      cards: const {},
    ),
  );
}
