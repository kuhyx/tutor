/// How the Claude Code program is started for one conversation.
library;

import 'dart:convert';

/// One JSON line of the program.
typedef ClaudeMessage = Map<String, Object?>;

/// Our answer to a hook: what the program sends us goes in, and what it takes
/// as the output of the hook comes out.
typedef ClaudeHook = Future<ClaudeMessage> Function(ClaudeMessage input);

/// The options of one conversation.
///
/// Settings, hooks, skills and MCP servers of the user are off, and no session
/// is saved: who wants them has to ask for it with [isIsolated].
class ClaudeOptions {
  /// With the instructions in [systemPrompt].
  const new({
    required this.program,
    required this.folder,
    required this.systemPrompt,
    this.model,
    this.effort,
    this.tools = const [],
    this.blockedTools = const [],
    this.permissionMode,
    this.schema,
    this.maxTurns,
    this.showsThinking = false,
    this.isIsolated = true,
    this.hooks = const {},
    this.environment = const {},
    this.onStderr,
  });

  /// The program, or a script that starts it in a sandbox.
  final String program;

  /// The folder in which it works.
  final String folder;

  /// Who the model is, in the place of its usual instructions.
  final String systemPrompt;

  /// The model; null for the usual one.
  final String? model;

  /// How long it thinks: `low`, `medium`, `high`, `xhigh` or `max`.
  final String? effort;

  /// The tools that it has; null for each tool of the program.
  final List<String>? tools;

  /// The tools that it never has.
  final List<String> blockedTools;

  /// As `bypassPermissions`; null for the usual one.
  final String? permissionMode;

  /// The JSON schema of each answer; null for plain text.
  final ClaudeMessage? schema;

  /// After so many turns it stops.
  final int? maxTurns;

  /// Whether the thinking comes, and each answer piece by piece.
  final bool showsThinking;

  /// Whether nothing of the user's own setup is loaded.
  final bool isIsolated;

  /// By the name of the event: who answers, in this program.
  final Map<String, ClaudeHook> hooks;

  /// Added to our own environment.
  final Map<String, String> environment;

  /// Gets each line that the program writes on stderr.
  final void Function(String line)? onStderr;

  /// The same with other values.
  ClaudeOptions copyWith({
    String? systemPrompt,
    String? model,
    String? effort,
    List<String>? tools,
    ClaudeMessage? schema,
    bool? showsThinking,
    Map<String, String>? environment,
    void Function(String line)? onStderr,
  }) => ClaudeOptions(
    program: program,
    folder: folder,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    model: model ?? this.model,
    effort: effort ?? this.effort,
    tools: tools ?? this.tools,
    blockedTools: blockedTools,
    permissionMode: permissionMode,
    schema: schema ?? this.schema,
    maxTurns: maxTurns,
    showsThinking: showsThinking ?? this.showsThinking,
    isIsolated: isIsolated,
    hooks: hooks,
    environment: environment ?? this.environment,
    onStderr: onStderr ?? this.onStderr,
  );

  /// The command line behind [program]. A value is in one word with its flag,
  /// so a value that starts with `-` is never read as a flag.
  List<String> get arguments => [
    '--output-format',
    'stream-json',
    '--verbose',
    '--system-prompt=$systemPrompt',
    '--tools=${tools?.join(',') ?? 'default'}',
    if (maxTurns case final most?) '--max-turns=$most',
    if (blockedTools.isNotEmpty) '--disallowedTools=${blockedTools.join(',')}',
    if (model case final model?) '--model=$model',
    if (permissionMode case final mode?) '--permission-mode=$mode',
    if (showsThinking) '--include-partial-messages',
    '--include-hook-events',
    if (isIsolated) ...[
      '--strict-mcp-config',
      '--setting-sources=',
      '--disable-slash-commands',
    ],
    '--no-session-persistence',
    if (showsThinking) ...[
      '--thinking=adaptive',
      '--thinking-display=summarized',
    ],
    if (effort case final effort?) '--effort=$effort',
    if (schema case final schema?) '--json-schema=${jsonEncode(schema)}',
    '--input-format',
    'stream-json',
  ];

  /// The whole environment of the program, made from [ours].
  Map<String, String> environmentFrom(Map<String, String> ours) => {
    for (final MapEntry(:key, :value) in ours.entries)
      // Else it takes itself for a part of the session that started us.
      if (key != 'CLAUDECODE' && key != 'CLAUDE_CODE_ENTRYPOINT') key: value,
    ...environment,
    'PWD': folder,
  };
}
