/// The requests about the focus projects; none asks a model.
library;

import 'dart:math';

import 'package:earned_time/earned_time.dart' show EarnedTime, Registry;
import 'package:earned_time/earned_time.dart' as earned show FocusProject;
import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/relay/focus_common.dart';
import 'package:tutor_server/src/relay/interview_handlers.dart';
import 'package:tutor_server/src/relay/interview_rows.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

/// A phone without a network on the way sends its taps late.
const int _oldestTapMs = 48 * 3600 * 1000;

/// The gates that a project can replace.
const _replaceable = {'leetcode', 'reading', 'tutor'};

Json _row(Project project, Day today) {
  final last = project.lastDay;
  final from = today < project.start ? project.start : today;
  var left = 0;
  for (var day = from; day <= last; day += 1) {
    left++;
  }
  return {
    'id': project.id,
    'name': project.name,
    'start': '${project.start}',
    'end': '$last',
    'days_left': left,
    'replaces': project.replaces,
    'daily_minutes': project.dailyMinutes,
    'unlock_minutes': project.unlockMinutes,
    'subjects': project.subjects,
    'site_patterns': project.sitePatterns,
    'work_url': project.workUrl,
    ...interviewFields(project),
  };
}

List<String> _texts(Object? list) => (list! as List<Object?>).cast<String>();

/// Serves every `focus_*` request.
class FocusHandlers {
  /// For [projects]; its clock must be that of the relay.
  new(this.projects);

  /// Where the projects are.
  final FocusProjects projects;

  late final _earned = EarnedTime(
    focus: (day) => switch (projects.active(day)) {
      null => null,
      final project => earned.FocusProject(
        start: project.start,
        dailyMinutes: project.dailyOn(day),
        replaces: project.replaces.toSet(),
      ),
    },
    log: projects.log,
  );

  /// The handlers by kind.
  Map<String, RequestHandler> get byKind => {
    'focus_status': _status,
    'focus_event': _event,
    'focus_create': _create,
    'focus_update': _update,
    'focus_end': _end,
    ...InterviewHandlers(projects).byKind,
  };

  Future<Json> _status(RequestContext context) => readProjects(() async {
    final today = todayOf(context);
    final store = context.engine.all.subjects;
    final active = projects.active(today);
    final listed = projects.list().indexed.toList()
      ..sort((a, b) {
        final (at, one) = a;
        final (otherAt, other) = b;
        final byAge = other.createdMs.compareTo(one.createdMs);
        if (byAge != 0) return byAge;
        final byStart = other.start.compareTo(one.start);
        return byStart != 0 ? byStart : at.compareTo(otherAt);
      });
    return {
      'day': '$today',
      'active': active == null ? null : await _active(context, active, today),
      'projects': [for (final (_, project) in listed) _row(project, today)],
      'gates': [
        for (final earner in _earned.earnersFor(today))
          {
            'id': earner.name,
            'label': earner.label,
            'replaceable': _replaceable.contains(earner.name),
          },
      ],
      'subjects': [
        for (final id in store.subjects())
          {'id': id, 'title': store.meta(id)?.title ?? id},
      ],
    };
  });

  /// The real minutes, as 121 of 120, and not those that pay; the bank is what
  /// is left over for tomorrow.
  Future<Json> _active(
    RequestContext context,
    Project project,
    Day today,
  ) async {
    final status = await projects.status(today);
    return {
      ..._row(project, today),
      'minutes': status.minutes,
      'carry_out': status.balance.carryOut,
      'unbacked_minutes': status.unbackedMinutes,
      ...activeInterview(projects, project, status, momentOf(context)),
    };
  }

  /// A tap on the timer, or a graded card of a check-in, which counts as work
  /// at the time of the answer.
  Future<Json> _event(RequestContext context) async {
    final (body, today) = (context.body, todayOf(context));
    final created = context.request.created;
    final tapped = body['ts']! as int;
    if (tapped < created - _oldestTapMs) {
      throw const RequestError(
        .badRequest,
        'focus_event: ts is more than 48 h old',
      );
    }
    final isCard = body['event'] == 'card';
    if (isCard) await _checkCard(context, today);
    return await readProjects(() async {
      await projects.recordActivity(
        isCard ? 'tutor' : 'timer',
        isCard ? 'heartbeat' : body['event']! as String,
        // The clock of the phone may be ahead.
        at: DateTime.fromMillisecondsSinceEpoch(min(tapped, created)),
        device: body['platform']! as String,
      );
      final said = (await projects.status(today)).toJson();
      return {
        for (final key in const [
          'name', 'minutes', 'daily_minutes', 'unlock_minutes', 'ends', //
          'replaces', 'carry_out', 'unbacked_minutes',
        ])
          key: said[key],
      };
    });
  }

  Future<void> _checkCard(RequestContext context, Day today) async {
    final subject = context.body['subject'] as String?;
    final card = context.body['card'] as String?;
    Never refuse(String why) =>
        throw RequestError(.badRequest, 'focus_event: $why');
    if (subject == null || card == null) {
      refuse('a card event needs subject and card');
    }
    final active = await readProjects(() async => projects.active(today));
    if (active == null || !active.subjects.contains(subject)) {
      refuse("${pythonReprOf(subject)} is not a subject of today's project");
    }
    if (!context.engine.all.subjects.cards(subject).containsKey(card)) {
      refuse('unknown card $subject/$card');
    }
  }

  Future<Json> _create(RequestContext context) => changeProjects(() async {
    final body = context.body;
    final name = body['name']! as String;
    final taken = {for (final project in projects.list()) project.id};
    final interview = newInterview(body);
    final made = await projects.create(
      projectId(name, taken),
      name: name,
      start: dayAt(body['start']),
      end: dayAt(body['end']),
      replaces: _texts(body['replaces']),
      dailyMinutes: body['daily_minutes']! as int,
      unlockMinutes: body['unlock_minutes']! as int,
      subjects: _texts(body['subjects']),
      sitePatterns: _texts(body['site_patterns']),
      workUrl: body['work_url'] as String? ?? '',
      kind: interview.kind,
      testAt: interview.testAt,
      inviteUrl: interview.inviteUrl,
      trips: interview.trips,
      weekendAnswers: interview.answers,
    );
    return {'id': made.id};
  });

  Future<Json> _update(RequestContext context) => changeProjects(() async {
    final (body, today) = (context.body, todayOf(context));
    final done = await projects.update(
      body['id']! as String,
      today: today,
      name: body['name']! as String,
      start: dayAt(body['start']),
      end: dayAt(body['end']),
      replaces: _texts(body['replaces']),
      dailyMinutes: body['daily_minutes']! as int,
      unlockMinutes: body['unlock_minutes']! as int,
      subjects: _texts(body['subjects']),
      sitePatterns: _texts(body['site_patterns']),
      // An old app never sends it: null keeps it, and empty clears it.
      workUrl: body['work_url'] as String?,
    );
    final from = done.effectiveFrom;
    return {
      'id': body['id'],
      'effective_from': '$from',
      if (from > today)
        'message':
            'Saved. Lower targets and newly replaced gates apply from $from; '
            'today keeps the old ones.',
    };
  });

  /// Ends a project: the day asked for, or today, is its last one. An end in
  /// the past would wipe out the minutes missing on that day, and the lock.
  Future<Json> _end(RequestContext context) => changeProjects(() async {
    final (body, today) = (context.body, todayOf(context));
    final id = body['id']! as String;
    final day = body['day'] == null ? today : dayAt(body['day']);
    if (day < today) {
      throw refusedFocus('cannot end ${pythonReprOf(id)} in the past ($day)');
    }
    await projects.end(id, day);
    return {};
  });
}
