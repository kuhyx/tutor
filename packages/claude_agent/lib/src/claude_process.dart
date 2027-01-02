/// The running Claude Code program: prompts in, messages out.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:claude_agent/src/claude_error.dart';
import 'package:claude_agent/src/claude_options.dart';

/// One program, and with it one conversation.
class ClaudeProcess {
  new _(this._process, this._options) {
    _process.stdin.done.ignore();
    unawaited(_process.exitCode.then((code) => _code = code));
    _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_options.onStderr ?? (_) {});
    unawaited(_read());
  }

  /// Starts it and waits until it is ready, for [patience] at most.
  static Future<ClaudeProcess> start(
    ClaudeOptions options, {
    Duration patience = const Duration(minutes: 1),
  }) async {
    final Process process;
    try {
      process = await Process.start(
        options.program,
        options.arguments,
        workingDirectory: options.folder,
        environment: options.environmentFrom(Platform.environment),
        includeParentEnvironment: false,
      );
    } on ProcessException catch (error) {
      throw ClaudeError('Failed to start Claude Code: $error');
    }
    final made = ClaudeProcess._(process, options);
    try {
      await made._sayHello().timeout(
        patience,
        onTimeout: () => throw const ClaudeError('Claude Code did not answer'),
      );
    } on Object {
      await made.close();
      rethrow;
    }
    return made;
  }

  static const _helloId = 'req_1';
  static const _grace = Duration(seconds: 5);

  final Process _process;
  final ClaudeOptions _options;
  final _hello = Completer<void>();
  final _sent = StreamController<ClaudeMessage>();
  late final StreamIterator<ClaudeMessage> _messages = StreamIterator(
    _sent.stream,
  );
  late final List<ClaudeHook> _hooks = [..._options.hooks.values];
  final _cancelled = <Object?>{};
  Future<void> _lastWrite = Future.value();
  IOException? _pipeError;
  int? _code;
  bool _isClosed = false;

  /// Sends one message of the user: a text, or the blocks of the API.
  ///
  /// A [ClaudeGone] says that the program had ended and has read nothing.
  Future<void> send(Object content) => _write({
    'type': 'user',
    'message': {'role': 'user', 'content': content},
    'parent_tool_use_id': null,
    'session_id': 'default',
  });

  /// What comes back for the last prompt, the `result` message last.
  ///
  /// It ends without one when the program ends well in the middle of a turn,
  /// and throws a [ClaudeExit] when it ends badly.
  Stream<ClaudeMessage> turn() async* {
    while (await _messages.moveNext()) {
      final message = _messages.current;
      yield message;
      if (message['type'] == 'result') return;
    }
  }

  /// Ends the program: it may finish by itself, then it has to.
  Future<void> close() async {
    _isClosed = true;
    _process.stdin.close().ignore();
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigkill]) {
      try {
        await _process.exitCode.timeout(_grace);
        break;
      } on TimeoutException {
        _options.onStderr?.call('claude_agent: still there, sends $signal');
        _process.kill(signal);
      }
    }
    await _process.exitCode;
  }

  /// A program that ends at once may close its input first: then the end says
  /// why, and not the broken pipe.
  Future<void> _sayHello() async {
    _hello.future.ignore();
    try {
      await _askHello();
    } on ClaudeGone catch (error) {
      _options.onStderr?.call('claude_agent: $error');
      await _hello.future.timeout(_grace, onTimeout: () => throw error);
    }
    await _hello.future;
  }

  Future<void> _askHello() => _write({
    'type': 'control_request',
    'request_id': _helloId,
    'request': {
      'subtype': 'initialize',
      'hooks': _options.hooks.isEmpty
          ? null
          : {
              for (final (at, event) in _options.hooks.keys.indexed)
                event: [
                  {
                    'matcher': null,
                    'hookCallbackIds': ['hook_$at'],
                  },
                ],
            },
    },
  });

  /// One after the other: a hook may be answered while a prompt goes out.
  Future<void> _write(ClaudeMessage message) {
    final done = _lastWrite.then((_) => _writeNow(message));
    _lastWrite = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _writeNow(ClaudeMessage message) async {
    if (_isClosed) throw const ClaudeGone('Claude Code was closed');
    if (_code case final code?) {
      throw ClaudeGone('Claude Code has ended (exit code: $code)');
    }
    if (_pipeError case final error?) {
      throw ClaudeGone('Claude Code does not read: $error');
    }
    try {
      _process.stdin.writeln(jsonEncode(message));
      await _process.stdin.flush();
    } on IOException catch (error) {
      _pipeError = error;
      throw ClaudeGone('Claude Code does not read: $error');
    }
  }

  Future<void> _read() async {
    ClaudeMessage? failed;
    String? broken;
    try {
      final lines = _process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());
      await for (final line in lines) {
        // Only the last line may be cut, by the end of the program.
        if (broken != null) throw ClaudeError('Not JSON: ${_start(broken)}');
        if (!line.trimLeft().startsWith('{')) continue;
        final ClaudeMessage message;
        try {
          message = jsonDecode(line) as ClaudeMessage;
        } on FormatException {
          broken = line;
          continue;
        }
        if (_isOurs(message)) continue;
        failed = message['type'] == 'result' && message['is_error'] == true
            ? message
            : null;
        _sent.add(message);
      }
      final code = await _process.exitCode;
      if (code != 0) throw ClaudeExit(code, result: failed);
      if (!_hello.isCompleted) {
        throw const ClaudeError('Claude Code ended before it was ready');
      }
    } on ClaudeError catch (error) {
      _options.onStderr?.call('claude_agent: $error');
      if (!_hello.isCompleted) {
        _hello.completeError(error);
      } else if (!_isClosed) {
        _sent.addError(error);
      }
    } finally {
      unawaited(_sent.close());
    }
  }

  /// Whether [message] is for this class; the others are of the conversation.
  bool _isOurs(ClaudeMessage message) {
    switch (message) {
      case {'type': 'control_response', 'response': final ClaudeMessage said}:
        if (said['request_id'] == _helloId && !_hello.isCompleted) {
          said['subtype'] == 'error'
              ? _hello.completeError(ClaudeError('${said['error']}'))
              : _hello.complete();
        }
      case {
        'type': 'control_request',
        'request_id': final Object id,
        'request': final ClaudeMessage asked,
      }:
        unawaited(_answer(id, asked));
      case {'type': 'control_cancel_request'}:
        _cancelled.add(message['request_id']);
      default:
        return false;
    }
    return true;
  }

  Future<void> _answer(Object id, ClaudeMessage asked) async {
    ClaudeMessage said;
    try {
      said = {'subtype': 'success', 'response': await _output(asked)};
    } on Object catch (error) {
      _options.onStderr?.call('claude_agent: a hook failed: $error');
      said = {'subtype': 'error', 'error': '$error'};
    }
    if (_cancelled.remove(id)) return;
    try {
      await _write({
        'type': 'control_response',
        'response': {...said, 'request_id': id},
      });
    } on ClaudeGone catch (error) {
      _options.onStderr?.call('claude_agent: nobody waits for a hook: $error');
    }
  }

  Future<ClaudeMessage> _output(ClaudeMessage asked) async {
    final at = switch (asked) {
      {'subtype': 'hook_callback', 'callback_id': final String id} =>
        int.tryParse(id.replaceFirst('hook_', '')) ?? -1,
      _ => throw ClaudeError('Unsupported request: ${asked['subtype']}'),
    };
    if (at < 0 || at >= _hooks.length) throw const ClaudeError('No such hook');
    return await _hooks[at](switch (asked['input']) {
      final ClaudeMessage input => input,
      _ => {},
    });
  }
}

String _start(String line) =>
    line.length > 100 ? '${line.substring(0, 100)}...' : line;
