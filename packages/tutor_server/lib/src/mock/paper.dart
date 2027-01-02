/// One mock as it is stored: what the app shows, the answers to it, and what
/// only the server knows.
///
/// A paper may be cut into sections of a quarter of an hour. Each has a clock
/// of its own, which stands still between two of them for as long as the
/// learner likes.
library;

import 'dart:math';

import 'package:tutor_server/src/practice/task.dart' show longestStep;
import 'package:tutor_server/src/store.dart';

/// How many minutes one task takes in the real test.
const _minutes = {'py_mcq': 2, 'py_code': 12, 'sql': 9};

/// One task: as the app shows it, and its key.
typedef MockTask = ({Json shown, Json key});

/// One mock.
class Paper {
  /// With the stored [data].
  const new(this.data);

  /// As it is stored.
  final Json data;

  /// Its id.
  String get id => data['id']! as String;

  /// The tasks, in the order of the paper.
  List<MockTask> get tasks {
    final keys = data['private']! as List<Object?>;
    return [
      for (final (at, shown) in (data['tasks']! as List<Object?>).indexed)
        (shown: shown! as Json, key: keys[at]! as Json),
    ];
  }

  /// The grades; null before the end.
  Json? get result => data['result'] as Json?;

  /// The last answer to each task.
  Map<String, String> get answers => {
    for (final MapEntry(:key, :value) in _answers.entries)
      key: (value! as Json)['text']! as String,
  };

  Json get _answers => data['answers']! as Json;

  List<Json>? get _sections => (data['blocks'] as List<Object?>?)?.cast();

  /// Whether it is cut into sections.
  bool get hasSections => data.containsKey('blocks');

  /// Starts a clock of [minutes] for the whole paper at [ms].
  void start(int ms, int minutes) => data.addAll({
    'started_ms': ms,
    'deadline_ms': ms + minutes * 60000,
    'minutes': minutes,
  });

  /// Keeps [text] as the answer to [task] from the time [ms].
  void answer(String task, String text, int ms) =>
      _answers[task] = {'text': text, 'ts': ms};

  /// When the time for [task] ends: 0 if its section did not start.
  int deadlineOf(String task) {
    for (final section in _sections ?? const <Json>[]) {
      if ((section['tasks']! as List<Object?>).contains(task)) {
        return section['deadline_ms'] as int? ?? 0;
      }
    }
    return data['deadline_ms']! as int;
  }

  /// Cuts it into sections for [minutes] and starts the first one at [ms].
  void cut(int minutes, int ms) {
    data['blocks'] = sectionsOf([
      for (final task in tasks) task.shown,
    ], minutes);
    _begin(0, ms);
  }

  void _begin(int at, int ms) {
    final section = _sections![at];
    final end = ms + (section['minutes']! as int) * 60000;
    section['started_ms'] = ms;
    data['deadline_ms'] = section['deadline_ms'] = end;
  }

  /// Whether section [at] may start: it is the next one or started already.
  bool canOpen(int at) => at <= _running + 1 && at < _sections!.length;

  /// Starts section [at] and tells whether that changed something.
  ///
  /// A clock starts once, so that no request can buy more time.
  bool open(int at, int ms) {
    if (at <= _running) return false;
    _begin(at, ms);
    return true;
  }

  int get _running =>
      _sections!.lastIndexWhere((one) => one.containsKey('started_ms'));

  /// As the app gets it.
  Json get shown => {
    'mock_id': id,
    for (final key in const [
      'started_ms', 'deadline_ms', 'minutes', 'tasks', 'notes', //
    ])
      key: data[key],
    if (hasSections) 'blocks': data['blocks'],
    'answers': answers,
    'result': ?result,
  };
}

/// The fewest sections for [minutes], with the [tasks] shared out by time.
///
/// The longest task goes first, into the section with the least work. The
/// minutes that are left over go to the sections with the most.
List<Json> sectionsOf(List<Json> tasks, int minutes) {
  final count = min((minutes / longestStep).ceil(), tasks.length);
  int cost(int at) => _minutes[tasks[at]['section']]!;
  int work(List<int> group) => group.fold(0, (sum, at) => sum + cost(at));
  final groups = [for (var at = 0; at < count; at++) <int>[]];
  void place(int at) => groups
      .reduce((least, one) => work(one) < work(least) ? one : least)
      .add(at);
  _mostFirst(tasks.length, cost).forEach(place);
  groups
    ..forEach(_sort)
    ..sort((one, other) => one.first.compareTo(other.first));
  final fullest = _mostFirst(count, (at) => work(groups[at]));
  final extra = {...fullest.take(minutes % count)};
  return [
    for (final (at, group) in groups.indexed)
      {
        'tasks': [for (final task in group) tasks[task]['id']],
        'minutes': minutes ~/ count + (extra.contains(at) ? 1 : 0),
      },
  ];
}

void _sort(List<int> group) => group.sort();

/// The numbers below [count], the ones with the most [cost] first.
List<int> _mostFirst(int count, int Function(int at) cost) =>
    [for (var at = 0; at < count; at++) at]..sort((one, other) {
      final more = cost(other).compareTo(cost(one));
      return more == 0 ? one.compareTo(other) : more;
    });
