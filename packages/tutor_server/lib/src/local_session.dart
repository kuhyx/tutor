/// The turn of a session from the local model while Claude's limit is spent.
///
/// [FallbackSession] keeps the conversation as text. While a recorded outage
/// lasts no program is started, and the same turn goes to the local model with
/// that text, in the same form. Only without a local model the outage is
/// thrown, and the app goes on with the drill.
///
/// Claude's next prompt starts with the turns it missed. A local turn may
/// teach, ask and grade. It never ends the card itself, records what is
/// learned, or changes the deck: these stay for good.
library;

import 'dart:convert';

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/outage.dart';
import 'package:tutor_server/src/phone_model.dart';
import 'package:tutor_server/src/revive.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/turn_schema.dart';
import 'package:tutor_server/src/weak_rules.dart';

/// What a local turn may never say, and what it says in its place.
const _keptOut = <String, Object?>{
  'card_done': false,
  'concepts_mastered': <Object?>[],
  'card_edits': <Object?>[],
};

/// The first words of the turns that Claude missed.
const recapHead =
    '[Your usage limit was spent for a while; a local model held these turns '
    'of this session. Carry on from them.]';

/// A session that the local model holds during an outage.
class FallbackSession extends TutorSession {
  /// With [options] for Claude and [local] in its place.
  new(super.options, super.host, {required this.local, super.patience})
    : _rules = '${options.systemPrompt}$weakRules';

  /// Answers while Claude is away.
  final LocalModel local;

  final String _rules;
  final List<Said> _history = [];

  /// So much of the history Claude has seen; the rest was local.
  int _seen = 0;

  @override
  Future<Reply> askRaw(Object prompt, {TraceObserver? onTrace}) async {
    // A free model is no Claude: its outage is not ours.
    if (isFreeBackend) return await super.askRaw(prompt, onTrace: onTrace);
    final text = promptText(prompt);
    Reply reply;
    var isClaude = true;
    try {
      await host.outages.ensureAvailable();
      reply = await askClaude(_caughtUp(prompt), onTrace: onTrace);
    } on ClaudeUnavailable catch (error) {
      host.warn('$error; the local model answers');
      reply = await _askLocal(text, error);
      isClaude = false;
      backend = Backend.local;
    }
    final answer = reply.structured;
    _history.addAll([
      (role: 'user', text: text),
      (
        role: 'assistant',
        text: pythonTruthOf(answer) ? pythonJsonEncode(answer) : reply.text,
      ),
    ]);
    if (isClaude) _seen = _history.length;
    return reply;
  }

  /// Claude's own turn; the session of the phone looks at its errors.
  Future<Reply> askClaude(Object prompt, {TraceObserver? onTrace}) =>
      super.askRaw(prompt, onTrace: onTrace);

  /// [prompt] after the turns that Claude missed.
  Object _caughtUp(Object prompt) {
    final missed = _history.skip(_seen);
    if (missed.isEmpty) return prompt;
    final turns = missed.map((one) => '${one.role}: ${one.text}').join('\n\n');
    final recap =
        "$recapHead\n\n$turns\n\n[The learner's new message follows.]\n\n";
    return prompt is List<Object?>
        ? [
            {'type': 'text', 'text': recap},
            ...prompt,
          ]
        : '$recap$prompt';
  }

  Future<Reply> _askLocal(String text, ClaudeUnavailable outage) async {
    final said = [..._history, (role: 'user', text: text)];
    final found = await local.chat(_rules, said, turnSchema);
    if (found == null) throw outage;
    final turn = {...found, ..._keptOut};
    return Reply(
      structured: turn,
      text: jsonEncode(turn),
      init: const {'model': localModelName, 'local': true},
    );
  }
}

/// A session of the engine: tools in the sandbox, thinking that shows, and the
/// local model in reserve. A free session has no reserve, and its weaker model
/// gets its rules last.
TutorSession tutorSession(
  String systemPrompt, {
  required ClaudeSetup setup,
  required ModelHost host,
  required LocalModel local,
}) {
  ClaudeOptions options(String prompt) =>
      ClaudeSetup.traced(setup.research(prompt));
  return isFreeBackend
      ? TutorSession(options('$systemPrompt$weakRules'), host)
      : FallbackSession(options(systemPrompt), host, local: local);
}
