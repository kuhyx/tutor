/// The login of the program in the sandbox: a copy of the access token only.
///
/// The login file of the host also holds the refresh token and the tokens of
/// each MCP server. Without a refresh token the program inside never refreshes,
/// which would log out the one of the host. So a token that is about to end is
/// refreshed by the host's own program first.
library;

import 'dart:io';

import 'package:claude_agent/claude_agent.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/tiers.dart';

/// The program refreshes its token so many milliseconds before its end.
const _margin = 300000;

/// The Claude program: `TUTOR_MODEL_CLI`, else the one in the PATH.
String realClaude(Map<String, String> environment) {
  final said = environment['TUTOR_MODEL_CLI'] ?? '';
  if (said.isNotEmpty) return said;
  final home = '${environment['HOME']}/.local/bin';
  // A service of systemd may have a PATH without ~/.local/bin.
  for (final folder in [...?environment['PATH']?.split(':'), home]) {
    final file = File('$folder/claude');
    if (folder.isNotEmpty && file.existsSync()) return file.path;
  }
  return '$home/claude';
}

/// Keeps the copy of the login in one scratch home fresh.
class ClaudeLogin {
  /// Copies into [home]; `refresh` renews the login of the host.
  new(
    this.home, {
    required this.environment,
    required this.warn,
    this._refresh,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// The scratch home of the sandbox.
  final Directory home;

  /// The environment of the server.
  final Map<String, String> environment;

  /// Gets each failure.
  final void Function(String) warn;

  final Future<void> Function()? _refresh;
  final DateTime Function() _clock;

  /// Copies the access token; when it ends, in milliseconds.
  ///
  /// Null, and nothing is written, when the host has no login to read.
  int? copy() {
    final said = environment['CLAUDE_CONFIG_DIR'] ?? '';
    final base = said.isEmpty ? '${environment['HOME']}/.claude' : said;
    final Json login;
    try {
      final read = pythonJsonDecodeBytes(
        File('$base/.credentials.json').readAsBytesSync(),
      );
      if (read case {'claudeAiOauth': final Json found}) {
        login = {...found}..remove('refreshToken');
      } else {
        throw const FormatException('no claudeAiOauth');
      }
    } on Exception catch (error) {
      warn('no Claude login of the host to copy: $error');
      return null;
    }
    final folder = Directory('${home.path}/.claude')
      ..createSync(recursive: true);
    final made = File('${folder.path}/.credentials.$pid.tmp')
      ..writeAsStringSync('');
    // Nobody else may read it, so this comes before the token does.
    final set = Process.runSync('chmod', ['600', made.path]);
    if (set.exitCode != 0) {
      throw FileSystemException('chmod: ${set.stderr}', made.path);
    }
    made
      ..writeAsStringSync(pythonJsonEncode({'claudeAiOauth': login}))
      ..renameSync('${folder.path}/.credentials.json');
    return (login['expiresAt'] as num?)?.toInt();
  }

  /// Copies the login, and has one that is about to end refreshed first.
  ///
  /// It never throws: the turn then shows the error of the program.
  Future<void> ensure() async {
    try {
      final end = copy();
      if (end == null) return;
      if (end - _clock().millisecondsSinceEpoch > _margin) return;
      await (_refresh ?? _refreshHost)();
      copy();
    } on Exception catch (error) {
      warn('could not refresh the Claude login: $error');
    }
  }

  /// One tiny call of the host's own program, with nothing loaded.
  Future<void> _refreshHost() async {
    final folder = home.parent..createSync(recursive: true);
    final program = realClaude(environment);
    final done = await Process.run(
      'timeout',
      [
        '60', program, '-p', 'Reply with OK.', '--tools=', //
        '--setting-sources=', '--strict-mcp-config', '--max-turns=1',
        '--no-session-persistence', '--model=$tutorModel',
      ],
      workingDirectory: folder.path,
      environment: {...environment}..remove('CLAUDECODE'),
      includeParentEnvironment: false,
    );
    if (done.exitCode != 0) throw ClaudeError('exit code ${done.exitCode}');
  }
}
