/// How an interview project looks in an answer, and how one is made.
library;

import 'package:focus_project/focus_project.dart';
import 'package:tutor_server/src/relay/focus_common.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// What only an interview has, for a new project.
typedef InterviewPart = ({
  String kind,
  WallTime? testAt,
  String inviteUrl,
  List<Trip> trips,
  Map<Day, bool> answers,
});

/// The Saturdays from [first] up to the day before [test].
List<Day> saturdaysBefore(Day test, Day first) => [
  for (
    var day = first + (DateTime.saturday - first.weekday) % 7;
    day < test;
    day += 7
  )
    day,
];

Json _away(Project project) => {
  'trips': [
    for (final trip in project.trips)
      {'start': '${trip.start}', 'end': '${trip.end}'},
  ],
  'weekend_answers': {
    for (final MapEntry(:key, :value) in project.weekendAnswers.entries)
      '$key': value,
  },
};

/// The fields of a row that only an interview has; else its kind alone.
Json interviewFields(Project project) => project.kind != interviewKind
    ? {'kind': focusKind}
    : {
        'kind': interviewKind,
        'test_at': project.testAt?.toString(),
        'invite_url': project.inviteUrl,
        ..._away(project),
      };

Json _duties(List<Milestone> milestones) => {
  'milestones': [for (final item in milestones) item.toJson()],
  'missed': milestones.any((item) => item.red),
};

/// The duties of the active [project], and the real targets of the day.
Json activeInterview(
  FocusProjects projects,
  Project project,
  FocusStatus status,
  DateTime now,
) {
  if (project.kind != interviewKind) return _duties(const []);
  final said = status.toJson();
  return {
    ..._duties(projects.milestones(project, now: now)),
    'daily_minutes': said['daily_minutes'],
    'unlock_minutes': said['unlock_minutes'],
  };
}

/// What the app needs after a change of the project [id].
Json afterChange(FocusProjects projects, String id, DateTime now) {
  final project = projects.list().firstWhere(
    (project) => project.id == id,
    orElse: () => throw UnknownProjectException(id),
  );
  return {
    ..._duties(projects.milestones(project, now: now)),
    ..._away(project),
  };
}

Never _refuse(String why) =>
    throw RequestError(.badRequest, 'focus_create: $why');

/// The interview in the [body] of `focus_create`.
InterviewPart newInterview(Json body) {
  final given = body['trips']! as List<Object?>;
  final invite = body['invite_url']! as String;
  final isHome = body['no_trip']! as bool;
  if (body['kind'] != interviewKind) {
    if (body['test_at'] != null ||
        invite.isNotEmpty ||
        given.isNotEmpty ||
        isHome) {
      _refuse('test_at, invite_url, trips and no_trip need kind interview');
    }
    return (
      kind: focusKind,
      testAt: null,
      inviteUrl: '',
      trips: const [],
      answers: const {},
    );
  }
  if (body['test_at'] == null) _refuse('an interview needs test_at');
  if (given.isNotEmpty == isHome) {
    _refuse('send trips, or no_trip true for none (exactly one)');
  }
  final trips = [
    for (final trip in given.cast<Json>())
      Trip(dayAt(trip['start']), dayAt(trip['end'])),
  ];
  final testAt = WallTime.tryParse(body['test_at']! as String)!;
  return (
    kind: interviewKind,
    testAt: testAt,
    inviteUrl: invite,
    trips: trips,
    // A weekend in an announced trip is a trip: with no answer, the question
    // about it would count as missed on its Thursday.
    answers: {
      for (final saturday in saturdaysBefore(testAt.day, dayAt(body['start'])))
        if (trips.any((trip) => trip.covers(saturday))) saturday: true,
    },
  );
}
