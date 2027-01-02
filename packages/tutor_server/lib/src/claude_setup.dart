/// How the Claude program is set up for the tutor.
///
/// It loads nothing of the user's own setup: no instructions, rules, hooks,
/// skills or MCP servers. The tutor's own conversation also has the local tools
/// of the program, inside a sandbox with a scratch home: it never sees the data
/// folder, the key of the ledger, the repository or `~/.claude`.
library;

import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/model_login.dart';
import 'package:tutor_server/src/research_budget.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/tiers.dart';
import 'package:tutor_server/src/turn_schema.dart';

/// Tools that act through the claude.ai account or reach other sessions, and
/// so are not held by the sandbox.
const blockedTools = [
  'RemoteTrigger', 'CronCreate', 'CronDelete', 'CronList', //
  'ScheduleWakeup', 'SendMessage', 'ListAgents', 'Workflow',
  'PushNotification', 'DesignSync',
];

/// The model of a free session: the best chain of the gateway.
const _freeModel = 'free-best';

/// So many milliseconds one shell command may take.
const _bashLimit = '30000';

const _quiet = {
  'CLAUDE_CODE_DISABLE_AUTO_MEMORY': '1',
  'DISABLE_TELEMETRY': '1',
};

/// Makes the options of the conversations of one server.
class ClaudeSetup {
  /// For the server with this [environment]; [sandbox] is the script that
  /// starts the program in its sandbox.
  const new({
    required this.environment,
    required this.sandbox,
    required this.warn,
  });

  /// The environment of the server.
  final Map<String, String> environment;

  /// The path of `scripts/tutor_model_sandbox.sh`.
  final String sandbox;

  /// Gets each thing that goes wrong.
  final void Function(String) warn;

  /// Without any tool. [schema] is the form of the answer; null for text.
  ClaudeOptions isolated(
    String systemPrompt, {
    Json? schema = turnSchema,
    String model = tutorModel,
    String effort = 'medium',
  }) {
    final folder = Directory('${dataDir(environment).path}/sandbox')
      ..createSync(recursive: true);
    return ClaudeOptions(
      program: realClaude(environment),
      folder: folder.path,
      systemPrompt: systemPrompt,
      model: model,
      effort: effort,
      schema: schema,
      environment: _quiet,
    );
  }

  /// One call on [tier], whose answer has the form [schema].
  ClaudeOptions call(String systemPrompt, Json schema, [Tier? tier]) =>
      isolated(
        systemPrompt,
        schema: schema,
        model: tier?.model ?? tutorModel,
        effort: tier?.effort ?? 'medium',
      );

  /// The scratch folder of the sandbox: `TUTOR_MODEL_SANDBOX`, else beside a
  /// copy of the data, else in the cache. Never in the live data folder.
  String get sandboxRoot {
    final said = environment['TUTOR_MODEL_SANDBOX'] ?? '';
    if (said.isNotEmpty) return said;
    return (environment['TUTOR_DATA'] ?? '').isNotEmpty
        ? '${dataDir(environment).path}/model-sandbox'
        : '${environment['HOME']}/.cache/tutor/sandbox';
  }

  /// With each local tool, in the sandbox, for a limited time. Nobody is there
  /// to allow a tool, so none asks.
  ClaudeOptions research(
    String systemPrompt, {
    bool isStructured = true,
    ResearchBudget? budget,
  }) {
    final root = sandboxRoot;
    final home = Directory('$root/home');
    final folder = Directory('${home.path}/work')..createSync(recursive: true);
    final login = ClaudeLogin(home, environment: environment, warn: warn)
      // The program may read it before the first prompt.
      ..copy();
    return applied(
      ClaudeOptions(
        program: sandbox,
        folder: folder.path,
        systemPrompt: systemPrompt,
        model: tutorModel,
        effort: 'medium',
        tools: null,
        blockedTools: blockedTools,
        permissionMode: 'bypassPermissions',
        schema: isStructured ? turnSchema : null,
        hooks: (budget ?? ResearchBudget(login: login)).hooks,
        environment: {
          ..._quiet,
          'DISABLE_AUTOUPDATER': '1',
          'BASH_DEFAULT_TIMEOUT_MS': _bashLimit,
          'BASH_MAX_TIMEOUT_MS': _bashLimit,
          'TUTOR_MODEL_SANDBOX': root,
          'TUTOR_MODEL_CLI': realClaude(environment),
        },
      ),
    );
  }

  /// The gateway of the free models; `TUTOR_FREE_GATEWAY` moves it.
  String get gateway {
    final said = environment['TUTOR_FREE_GATEWAY'] ?? '';
    return said.isEmpty ? 'http://127.0.0.1:20128' : said;
  }

  /// The key of the gateway; empty when there is none.
  String get gatewayKey {
    final file = File('${environment['HOME']}/.config/omniroute/api_key');
    return file.existsSync() ? pythonStrip(file.readAsStringSync()) : '';
  }

  /// [options] on the free models while a free request runs, else the same.
  ClaudeOptions applied(ClaudeOptions options) {
    if (!isFreeBackend) return options;
    return options.copyWith(
      model: _freeModel,
      environment: {
        ...options.environment,
        'ANTHROPIC_BASE_URL': gateway,
        'ANTHROPIC_AUTH_TOKEN': gatewayKey,
        'ANTHROPIC_MODEL': _freeModel,
        'ANTHROPIC_SMALL_FAST_MODEL': _freeModel,
        'CLAUDE_CODE_SUBAGENT_MODEL': _freeModel,
        'TUTOR_MODEL_GATEWAY_PORT': '${Uri.parse(gateway).port}',
      },
    );
  }

  /// [options] for a turn of the tutor: the thinking shows and comes piece by
  /// piece. With less effort the model did not think at all.
  static ClaudeOptions traced(ClaudeOptions options) =>
      options.copyWith(showsThinking: true, effort: 'high');
}
