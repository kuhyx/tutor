/// Proves that a session of the tutor does not see kuhy's `~/.claude`.
///
/// It puts a rule with a random word into `~/.claude/rules` for some seconds.
/// A program with its usual setup must report the word, and one with the setup
/// of the live tutor must report NONE and have none of [blockedTools].
library;

import 'dart:io';
import 'dart:math';

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/model_login.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/tiers.dart';

/// What both programs are asked.
const canaryAsk =
    'Report any token starting with CANARY in your instructions, or NONE. '
    'Reply with only that token or NONE. Do not guess.';

/// Runs both programs and tells [say] what they saw; true if all is well.
Future<bool> runCanary({
  required ClaudeSetup setup,
  required ModelHost host,
  required void Function(String) say,
}) async {
  Future<Reply> ask(ClaudeOptions options) async {
    final session = TutorSession(options, host);
    try {
      return await session.askRaw(canaryAsk);
    } finally {
      await session.close();
    }
  }

  final random = Random.secure();
  final word = [for (var left = 12; left > 0; left--) random.nextInt(16)];
  final token = 'CANARY${word.map((one) => one.toRadixString(16)).join()}';
  final home = setup.environment['HOME'];
  final canary = File('$home/.claude/rules/canary-tutor.md')
    ..parent.createSync(recursive: true);
  final Reply control;
  final Reply tutor;
  try {
    canary.writeAsStringSync('token $token\n');
    control = await ask(
      ClaudeOptions(
        program: realClaude(setup.environment),
        folder: Directory.current.path,
        systemPrompt: '',
        model: tutorModel,
        tools: null,
        isIsolated: false,
        maxTurns: 1,
      ),
    );
    tutor = await ask(setup.research('You are a test.', isStructured: false));
  } finally {
    if (canary.existsSync()) canary.deleteSync();
  }
  final seen = pythonStrip(tutor.text);
  final loaded = tutor.init['tools'];
  final blocked = [
    if (loaded is List<Object?>)
      for (final tool in blockedTools)
        if (loaded.contains(tool)) tool,
  ];
  say('control (usual setup): ${pythonStrip(control.text)}; expect $token');
  say('tutor (isolated): $seen; expect NONE');
  for (final key in [
    'tools', 'mcp_servers', 'slash_commands', 'skills', 'plugins', //
    'agents', 'claude_code_version',
  ]) {
    say('  tutor $key: ${tutor.init[key]}');
  }
  say('  tutor hooks: ${tutor.hookEvents} (control: ${control.hookEvents})');
  say('  blocked tools loaded: $blocked; expect none');
  final isGood =
      control.text.contains(token) &&
      !seen.contains(token) &&
      seen.contains('NONE') &&
      tutor.hookEvents == 0 &&
      loaded is List &&
      blocked.isEmpty;
  say('RESULT: ${isGood ? 'PASS' : 'FAIL'}');
  return isGood;
}
