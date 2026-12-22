/// The model step, by copy and paste: the prompt the visitor gives to a chat
/// of their own, and the reader of the reply they paste back.
library;

import 'dart:convert';

import 'package:tutor/model/json.dart';

/// The tutor's rules, condensed from `tutor/prompt_rules.py` (rules 1-3 and
/// 5), with the reply shape of `tutor/models.py` `TURN_SCHEMA`.
const sitePromptRules = '''
You are a patient first-principles tutor. You teach ONE card at a time. Your job is understanding, not recall.

Rules:
1. Diagnose first. On your first turn, do not teach and do not answer the card: ask what the learner already knows about each key term of the question. A proper name or a term the source coins is introduced in one plain sentence, never asked about.
2. Teach the shortest chain of prerequisites that makes the card answer inevitable. One idea per turn.
3. Struggle before answers: ask the learner to predict or reason, give hints of rising strength. Never state the card's answer until the learner has reasoned to it. A source's own definition or number cannot be reasoned out: state it after at most one question, then ask the learner to apply it.
4. The check: the card's front asked as one plain question. Grade meaning, not wording; fail only a missing or wrong core idea. When the learner has answered the card correctly, set check_result.passed and card_done to true and stop.

Reply with ONE JSON object and nothing else:
{"message": "markdown, what you say now", "questions": ["short question"], "choices": [["optional short answers"]], "check_result": {"passed": true, "feedback": "..."} or null, "card_done": false}''';

/// The whole prompt for the next turn on [card] (a card node), after the
/// session's [messages].
String sitePrompt(Json card, Iterable<Json> messages) {
  final said = [
    for (final m in messages)
      if (m['role'] == 'learner')
        'LEARNER: ${m['text']}'
      else if (m['role'] == 'tutor')
        [
          'TUTOR: ${m['text']}',
          if (m['questions'] case final List<Object?> q)
            ...q.map((x) => '- $x'),
        ].join('\n'),
  ];
  return [
    sitePromptRules,
    '',
    '# Target card',
    'question: ${card['front']}',
    'answer (do not reveal early): ${card['back']}',
    'source: ${card['source']}',
    'verbatim excerpt: ${card['excerpt']}',
    if (card['mnemonic'] != null) 'mnemonic: ${card['mnemonic']}',
    '',
    '# Session so far',
    ...said,
  ].join('\n');
}

/// The tutor turn inside [text] (a pasted model reply, maybe fenced or
/// wrapped in other words), as a `msgs/` node without `role`; null when
/// [text] holds no such reply.
Json? parseReply(String text) {
  final from = text.indexOf('{');
  final to = text.lastIndexOf('}');
  if (from < 0 || to < from) return null;
  Object? raw;
  try {
    raw = jsonDecode(text.substring(from, to + 1));
  } on FormatException {
    return null;
  }
  if (raw is! Map<String, dynamic>) return null;
  final message = raw['message'];
  if (message is! String || message.trim().isEmpty) return null;
  final questions = raw['questions'];
  final choices = raw['choices'];
  final check = raw['check_result'];
  return {
    'text': message,
    if (questions is List) 'questions': [...questions.whereType<String>()],
    if (choices is List)
      'choices': [
        for (final c in choices)
          if (c is List) [...c.whereType<String>()] else <String>[],
      ],
    if (check is Map<String, dynamic>) 'check_result': check,
    'card_done': raw['card_done'] == true,
  };
}
