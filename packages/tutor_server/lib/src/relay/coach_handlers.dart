/// The requests `lc_list`, `lc_open` and `lc_run`
/// (`DOCS-contract-coach.md`).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:focus_project/focus_project.dart';
import 'package:tutor_server/src/coach/coach.dart';
import 'package:tutor_server/src/coach/coach_program.dart';
import 'package:tutor_server/src/coach/coach_prompt.dart';
import 'package:tutor_server/src/coach/coach_state.dart';
import 'package:tutor_server/src/coach/solution_run.dart';
import 'package:tutor_server/src/relay/coach_request.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/state_files.dart';
import 'package:tutor_server/src/store.dart';

const _mostExamples = 200;
const _mostRows = 10;
const _noExamples =
    "[cannot run this problem's examples locally: test it on LeetCode]";
const _suggested = <String, Object?>{
  'name': 'palindromes-dp',
  'problems': [
    'longest-palindromic-subsequence',
    'longest-palindromic-substring',
    'palindromic-substrings',
    'valid-palindrome',
    'valid-palindrome-ii',
    'longest-palindrome',
    'minimum-insertion-steps-to-make-a-string-palindrome',
  ],
};

Never _refuse(String why) => throw RequestError(.badRequest, why);

/// Serves `lc_list`, `lc_open` and `lc_run`.
class CoachHandlers {
  /// With the problems of [coach]; [run] runs his code, [newId] names a talk.
  const new(this.coach, this.projects, this.run, {this.newId = newStateId});

  /// The coach.
  final Coach coach;

  /// The focus projects.
  final FocusProjects projects;

  /// The databases and the sandbox.
  final SolutionRun run;

  /// Makes an id of twelve hex signs.
  final String Function() newId;

  /// By the kind of the request.
  Map<String, RequestHandler> get byKind => {
    'lc_list': _list,
    'lc_open': _open,
    'lc_run': _run,
  };

  CoachRequest _of(RequestContext context) =>
      CoachRequest(context, coach, projects);

  Future<Json> _list(RequestContext context) async => {
    'recent': recentTalks(_of(context).files),
    'clusters': [_suggested, ...await coach.clusters()],
    'due': await coach.due(),
  };

  Future<Json> _open(RequestContext context) async {
    final request = _of(context);
    final body = request.body;
    if (body['lc_id'] != null) {
      final state = request.state;
      return {..._shown(request.id, state), 'thread': state['thread']};
    }
    final problem = await _problem(body);
    final kind = problem['kind']! as String;
    final languages = languagesOf(kind);
    final language = body['lang'] as String? ?? languages.first;
    if (!languages.contains(language)) {
      _refuse('$language is not a language of this $kind problem');
    }
    final (id, state) = (newId(), freshTalk(problem, language, request.ms));
    final talk = request.talk;
    await talk.log(state, 'session_start', {'app': 'tutor', 'lang': language});
    final got = await talk.reply(state, openerAsk, (
      ceiling: -1,
      said: '',
      note: '',
      isFree: false,
    ));
    state.say(got.text);
    request.save(id, state);
    await request.beat();
    return {
      ..._shown(id, state),
      'reply_md': got.text,
      'model': got.local ?? coachModel,
    };
  }

  /// The problem that he names, or the one that he pasted.
  Future<Json> _problem(Json body) async {
    if (body['statement'] case final String statement) {
      final title = body['title'] as String? ?? '';
      final hash = '${sha256.convert(utf8.encode(statement))}';
      return {
        'slug': 'paste-${hash.substring(0, 8)}',
        'title': title.isEmpty ? 'Pasted' : title,
        'difficulty': 'medium',
        'kind': sqlLanguages.contains(body['lang']) ? 'sql' : 'algo',
        'statement_md': statement,
        'starter': <String, Object?>{},
      };
    }
    final named = body['problem'] as String?;
    if (named == null) _refuse('lc_open needs problem, statement or lc_id');
    final Json got;
    try {
      got = await coach.fetch(named);
    } on CoachError catch (error, trace) {
      final refusal = switch (error.fault) {
        .lookup => const RequestError(
          .badRequest,
          'that problem has no public statement; paste it',
          extra: {'reason': 'paste_statement'},
        ),
        .os => RequestError(
          .workerError,
          'LeetCode is unreachable: $error',
          mayRetry: true,
        ),
        .value => RequestError(.badRequest, error.message),
        .runtime => null,
      };
      if (refusal == null) rethrow;
      Error.throwWithStackTrace(refusal, trace);
    }
    return {
      for (final name in const [
        'slug', 'title', 'difficulty', 'kind', 'statement_md', 'starter', //
      ])
        name: got[name],
    };
  }

  Json _shown(String id, Json state) => {
    'lc_id': id,
    for (final name in const ['slug', 'title', 'difficulty', 'kind', 'lang'])
      name: state[name],
    'langs': languagesOf(state.kind),
    'statement_md': state['statement_md'],
    'starter': state['starter'],
    'model': coachModel,
    'retest': false,
    'state': talkView(state),
  };

  Future<Json> _run(RequestContext context) async {
    final request = _of(context);
    final state = request.state;
    final (language, code) = (
      request.body['lang']! as String,
      request.body['code']! as String,
    );
    if (!languagesOf(state.kind).contains(language)) {
      _refuse('$language is not a language of this ${state.kind} problem');
    }
    if (!state.isOpen) {
      return {
        'state': talkView(state),
        'held': true,
        'note': '[code held back: pass the requirement list first]',
      };
    }
    final got = await run(
      language,
      code,
      state.statement,
      state.starterOf(language),
    );
    final examples = (got['examples']! as List<Object?>).cast<Json>();
    final isOk = got.has('ok');
    final hasNone = got.has('no_examples') || (isOk && examples.isEmpty);
    final passed = examples.where((one) => one.has('ok')).length;
    if (!state.has('code_seen')) await request.talk.log(state, 'code');
    _note(
      state,
      code,
      examples,
      isRight: isOk && examples.isNotEmpty && passed == examples.length,
      hasNone: hasNone,
    );
    request.save(request.id, state);
    await request.beat();
    return {
      if (hasNone) 'note': _noExamples,
      ...got,
      'no_examples': hasNone,
      if (examples.length > _mostExamples) ...{
        'examples': examples.sublist(0, _mostExamples),
        'truncated': true,
      },
      'passed': passed,
      'total': examples.length,
      'state': talkView(state),
    };
  }
}

/// Writes the run of [code] down in [state].
void _note(
  Json state,
  String code,
  List<Json> examples, {
  required bool isRight,
  required bool hasNone,
}) {
  for (final one in examples) {
    if (one
        case {
          'ok': false,
          'columns': final List<Object?> columns,
          'rows': final List<Object?> rows,
        }
        when rows.isNotEmpty) {
      state['last_table'] = _table(columns, rows);
      break;
    }
  }
  state.addAll({
    'code_seen': true,
    'last_code': code,
    'failed': !(isRight || hasNone),
    'ran_ok': state.has('ran_ok') || isRight,
    'no_examples': state.has('no_examples') || hasNone,
    'runs': (state['runs'] as int? ?? 0) + 1,
  });
}

String _table(List<Object?> columns, List<Object?> rows) => [
  '| ${columns.join(' | ')} |',
  '|${'---|' * columns.length}',
  for (final row in rows.take(_mostRows).cast<List<Object?>>())
    '| ${row.join(' | ')} |',
].join('\n');
