/// What can go wrong between us and the Claude Code program.
library;

import 'package:claude_agent/src/claude_options.dart';

/// The program did not do its part.
class ClaudeError implements Exception {
  /// With a [message] for the log.
  const new(this.message);

  /// What happened.
  final String message;

  @override
  String toString() => message;
}

/// The program ended before a prompt reached it: the prompt can be sent again
/// to a new one, and nothing is asked twice.
class ClaudeGone extends ClaudeError {
  /// With a [message] for the log.
  const new(super.message);
}

/// The program ended by itself and not well.
class ClaudeExit extends ClaudeError {
  /// With the exit [code], and the [result] if it told one before it ended.
  new(this.code, {this.result})
    : super(
        result == null
            ? 'Command failed with exit code $code'
            : 'Claude Code returned an error result: ${errorText(result)} '
                  '(exit code: $code)',
      );

  /// The exit code; below zero for a signal.
  final int code;

  /// The `result` message that says why; null when there was none.
  final ClaudeMessage? result;

  /// The best text of a failed `result` message.
  static String errorText(ClaudeMessage result) {
    final errors = [
      if (result['errors'] case final List<Object?> errors)
        for (final error in errors)
          if ('${error ?? ''}'.trim().isNotEmpty) '$error',
    ];
    if (errors.isNotEmpty) return errors.join('; ');
    if (result['result'] case final String text when text.trim().isNotEmpty) {
      return text.trim();
    }
    return switch (result['subtype']) {
      final String kind when kind.isNotEmpty && kind != 'success' => kind,
      _ => 'API status ${result['api_error_status'] ?? 'unknown'}',
    };
  }
}
