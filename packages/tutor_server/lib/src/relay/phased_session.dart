/// A session of the engine that says what it does to the request it serves.
///
/// Words to the model are the tutor who thinks; pictures to it are the check of
/// the pictures; and a turn that asked for some is fetching them in between. A
/// turn of the web page belongs to no claim, so it says nothing.
library;

import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/claude_setup.dart';
import 'package:tutor_server/src/local_model.dart';
import 'package:tutor_server/src/local_session.dart';
import 'package:tutor_server/src/model_host.dart';
import 'package:tutor_server/src/relay/claim.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/turn.dart';
import 'package:tutor_server/src/weak_rules.dart';

/// Has the request that is served now.
class Serving {
  /// Its claim; null for none.
  Claim? claim;
}

/// Tells [serving] what it does. While Claude is away the local model answers.
class PhasedSession extends FallbackSession {
  /// With [options] for Claude.
  new(super.options, super.host, {required super.local, required this.serving});

  /// Has the claim.
  final Serving serving;

  @override
  Future<(TutorTurn, Reply)> ask(
    Object prompt, {
    TraceObserver? onTrace,
  }) async {
    final isCheck = prompt is List;
    serving.claim?.phase = isCheck ? .checkingImages : .thinking;
    final (turn, reply) = await super.ask(
      prompt,
      // What the check of the pictures thinks is not of the turn.
      onTrace:
          onTrace ??
          (isCheck ? null : (trace) => serving.claim?.showTrace(trace)),
    );
    if (!isCheck && (turn.images.isNotEmpty || turn.diagram != null)) {
      serving.claim?.phase = .images;
    }
    return (turn, reply);
  }
}

/// A session for an engine behind the relay: as `tutorSession`, but it tells
/// [serving] what it does.
TutorSession phasedSession(
  String systemPrompt, {
  required ClaudeSetup setup,
  required ModelHost host,
  required LocalModel local,
  required Serving serving,
}) => PhasedSession(
  ClaudeSetup.traced(
    setup.research(isFreeBackend ? '$systemPrompt$weakRules' : systemPrompt),
  ),
  host,
  local: local,
  serving: serving,
);
