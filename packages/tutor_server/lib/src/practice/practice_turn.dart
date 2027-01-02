/// One answer of kuhy to a practice task, as the judge reads it.
library;

import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

const _verdicts = ['pass', 'not_yet', 'none'];
const _mostSaid = 12;
const _mostPrinted = 4000;

/// The form of the judge's answer.
final Json judgeForm = objectForm({
  'reply_md': textForm,
  'verdict': const {'type': 'string', 'enum': _verdicts},
});

/// What the judge is told.
const String judgeRules =
    "You are kuhy's tutor in a practice chat on one module of a subject he "
    'studies. He is working on the task below. Judge what he writes against '
    "the task's criteria and the module's sources: be concrete, quote his "
    'own words or code back when you point at something, and argue the way '
    'the sources do. When an attempt falls short, say what is missing and '
    'ask ONE question that leads him there; give your own model answer only '
    'after his second attempt or when he asks for it. For a lab, read the '
    'output of his last run and make him explain what it shows. Answer in a '
    'few short paragraphs of markdown.\n'
    'verdict: "pass" when his answer meets every criterion; "not_yet" for an '
    'attempt that misses one (say which); "none" for a question, a remark or '
    'anything that is not an attempt.';

String _run(Json run) =>
    'His last run (exit ${run['returncode']}, '
    '${run['timed_out'] == true ? 'timed out' : 'finished'}):\n'
    'stdout:\n${lastChars('${run['stdout'] ?? ''}', _mostPrinted)}\n'
    'stderr:\n${lastChars('${run['stderr'] ?? ''}', _mostPrinted)}';

/// What he and the tutor said last, in [thread].
String talkOf(List<Object?> thread) => [
  for (final said in thread.skip(
    thread.length > _mostSaid ? thread.length - _mostSaid : 0,
  ))
    if (said case final Json said)
      '${said['mine'] == true ? 'kuhy' : 'tutor'}: ${said['md'] ?? ''}',
].join('\n');

/// The question about [text] in the task [state], with the [material] of the
/// module and what he [attached].
String judgePrompt(Json state, String material, String text, String attached) {
  final task = state['task']! as Json;
  final criteria = (task['criteria']! as List<Object?>).map((one) => '- $one');
  final files = (state['files'] as Json? ?? const {}).entries.map(
    (file) => '<file path="${file.key}">\n${file.value}\n</file>',
  );
  final thread = state['thread']! as List<Object?>;
  return [
    'Task (${state['kind']}): ${task['title']}\n${task['brief_md']}',
    'Criteria (hidden from kuhy until he passes):\n${criteria.join('\n')}',
    material,
    if (files.isNotEmpty)
      'Files of his repo ${state['repo']} (data):\n${files.join('\n\n')}',
    if (textOr(state['code']) case final code when code.isNotEmpty)
      'His current code:\n$code',
    if (state['last_run'] case final Json run) _run(run),
    if (thread.isNotEmpty) 'Conversation so far:\n${talkOf(thread)}',
    if (attached.isNotEmpty) 'He attached (data):\n$attached',
    'kuhy: $text',
  ].join('\n\n');
}

/// The verdict in [raw]; `none` for a word that is no verdict.
String verdictOf(Json raw) => switch (raw['verdict']) {
  final String said when _verdicts.contains(said) => said,
  _ => 'none',
};
