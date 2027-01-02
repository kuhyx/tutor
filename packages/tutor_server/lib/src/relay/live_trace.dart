/// `sessions/{sid}/progress`: the thoughts and tool calls of a turn, live.
///
/// It only grows, so each event of a stream carries just what is new: the first
/// write puts the request and the first steps, later ones merge in new `s0001`
/// keys. The text of the reply goes to `draft/e1/c0001` in the same way; a new
/// `e` starts when the model starts its text over, and the app shows the last.
library;

import 'dart:async';

import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/relay/tree.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/trace.dart';

/// The least time between two writes for a request with [body]: the phone pays
/// for each with its battery.
Duration traceInterval(Json body) =>
    Duration(milliseconds: body['device'] == 'phone' ? 2000 : 500);

String _numbered(String letter, int number) =>
    '$letter${'$number'.padLeft(4, '0')}';

/// Writes the trace of one request.
class TracePublisher {
  /// Of [request] to the session [session], at most once per [every].
  new(
    this._tree,
    this.session,
    this.request, {
    required this.every,
    required this.log,
  });

  final Tree _tree;

  /// The session.
  final String session;

  /// The id of the request.
  final String request;

  /// The least time between two writes.
  final Duration every;

  /// Takes a line for each write that failed.
  final RelayLog log;

  Trace? _trace;
  int _sent = 0; // chunks of [_trace] that are written
  int _steps = 0; // keys in use; the trace of a second try goes on after them
  bool _isWritten = false;
  bool _isTouched = false;
  final _stopped = Completer<void>();
  Completer<void> _news = Completer<void>();
  (Trace, int)? _draftOf;
  int _draftSent = 0; // code points
  int _draftPieces = 0;
  int _drafts = 0;

  String get _path => 'sessions/$session/progress';

  /// [trace] grew. Another object is a second try, read from its start.
  void update(Trace trace) {
    if (!identical(trace, _trace)) _sent = 0;
    _trace = trace;
    _wake();
  }

  void _wake() {
    if (!_news.isCompleted) _news.complete();
  }

  /// Writes at once and then once per interval, until [stop].
  Future<void> run() async {
    while (true) {
      await _news.future;
      if (_stopped.isCompleted) return;
      _news = Completer<void>();
      try {
        await _flush();
      } on RtdbError catch (error) {
        log('WARNING', 'progress write failed: ${describeError(error)}');
        _wake(); // the next round tries again
      }
      await _stopped.future.timeout(every, onTimeout: () {});
    }
  }

  /// Ends [run]; what is not written yet stays unwritten.
  void stop() {
    if (!_stopped.isCompleted) _stopped.complete();
    _wake();
  }

  Future<void> _flush() async {
    final trace = _trace;
    if (trace == null) return;
    final end = trace.chunks.length;
    final fresh = {
      for (final (at, step) in traceSteps(
        trace.chunks.sublist(_sent, end),
      ).indexed)
        _numbered('s', _steps + at + 1): step,
    };
    final draft = _draftPiece(trace);
    final epoch = 'e$_drafts';
    if (fresh.isEmpty && draft == null) return;
    final piece = {_numbered('c', _draftPieces + 1): ?draft};
    if (_isWritten) {
      if (fresh.isNotEmpty) await _tree.patch('$_path/steps', fresh);
      if (draft != null) await _tree.patch('$_path/draft/$epoch', piece);
    } else {
      _isTouched = true; // before: a write that failed may still land
      await _tree.put(_path, {
        'rid': request,
        if (fresh.isNotEmpty) 'steps': fresh,
        if (draft != null) 'draft': {epoch: piece},
      });
      _isWritten = true;
    }
    if (identical(trace, _trace)) _sent = end;
    _steps += fresh.length;
    _draftSent += lengthOf(draft ?? '');
    _draftPieces += piece.length;
  }

  /// The text of the reply that is not written yet.
  String? _draftPiece(Trace trace) {
    final source = (trace, trace.draftEpoch);
    if (source != _draftOf && trace.draft.isNotEmpty) {
      _draftOf = source;
      _draftSent = _draftPieces = 0;
      _drafts++;
    }
    if (source != _draftOf || lengthOf(trace.draft) <= _draftSent) return null;
    return String.fromCharCodes(trace.draft.runes.skip(_draftSent));
  }

  /// Removes what this request wrote; false when that failed.
  Future<bool> clear() async {
    if (!_isTouched) return true;
    try {
      await _tree.delete(_path);
    } on RtdbError catch (error) {
      log('WARNING', 'progress of $session stays: ${describeError(error)}');
      return false;
    }
    _isWritten = _isTouched = false;
    return true;
  }
}
