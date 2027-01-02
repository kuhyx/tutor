/// The hooks of a turn with tools: a fresh login, then a limit of time.
library;

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/model_login.dart';

/// The tool that hands back the turn. It is never refused, or a late turn
/// would fail.
const _answerTool = 'StructuredOutput';

/// A subagent with the isolation "remote" runs in the cloud, on the account.
const _subagentTools = {'Task', 'Agent'};

const _remote =
    "Remote subagents are off: research runs on this machine's sandbox only. "
    'Run the subagent without isolation "remote".';

/// So long one turn may use its tools.
const researchLimit = Duration(seconds: 90);

/// Refuses each tool when the time of the turn is up, so that the tutor
/// answers with what it has.
class ResearchBudget {
  /// With [login] renewed at each prompt.
  new({this.limit = researchLimit, this.login, Duration Function()? now})
    : _now = now ?? _sinceStart;

  static final _running = Stopwatch()..start();

  static Duration _sinceStart() => _running.elapsed;

  /// So long the tools may run.
  final Duration limit;

  /// The copy of the login in the sandbox.
  final ClaudeLogin? login;

  final Duration Function() _now;
  Duration? _started;

  /// A turn begins now.
  void start() => _started = _now();

  /// The hooks by the name of their event.
  Map<String, ClaudeHook> get hooks => {
    'UserPromptSubmit': (_) async {
      await login?.ensure();
      start();
      return {};
    },
    'PreToolUse': (input) async => beforeTool(input),
  };

  /// What the program hears before the tool call [input]: nothing, or a no.
  ClaudeMessage beforeTool(ClaudeMessage input) {
    final tool = input['tool_name'];
    if (input case {'tool_input': {'isolation': 'remote'}}
        when _subagentTools.contains(tool)) {
      return _refuse(_remote);
    }
    final started = _started;
    if (started == null || tool == _answerTool || _now() - started < limit) {
      return {};
    }
    final seconds = limit.inMicroseconds / Duration.microsecondsPerSecond;
    return _refuse(
      'Research time is up: ${pythonGeneral(seconds)} seconds of this turn '
      'have passed. No more tool calls this turn; answer now with what you '
      'have, and say what you could not check.',
    );
  }

  static ClaudeMessage _refuse(String reason) => {
    'hookSpecificOutput': {
      'hookEventName': 'PreToolUse',
      'permissionDecision': 'deny',
      'permissionDecisionReason': reason,
    },
  };
}
