/// Asks a free model once more when its turn had no valid structured output.
///
/// It does that now and then, and a plain second try goes through. Each failure
/// is logged in the transcript. After two the app offers to try again: that is
/// the output of a free model, and no fault of the tutor. A failure of Claude
/// stays an error.
library;

import 'package:tutor_server/src/backend_mode.dart';
import 'package:tutor_server/src/model_fault.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';

const _again =
    '[Your last reply was not valid structured output, so the learner saw '
    'nothing. Answer his last message again, now by calling the '
    'StructuredOutput tool ONCE with a JSON object holding exactly these '
    'fields: message, questions, low_effort, check, check_result, images, '
    'diagram, concepts_mastered, card_done, choices, shader, figure, '
    'card_edits. message is non-empty text; card_done is false; a list field '
    'with nothing in it is []. On a turn that poses no check and grades '
    'none: "check": null, "check_result": null. No text outside the tool '
    'call.]';

bool _isRetried(SessionError error) =>
    isFreeBackend &&
    (error.message.contains(schemaMark) ||
        error.message.contains(noOutputMark));

/// The turn of [session] for [prompt]; [log] adds a line to its transcript.
Future<(TutorTurn, Reply)> askOrRetry(
  TutorSession session,
  String prompt,
  void Function(Json event) log,
) async {
  void failed(int attempt, SessionError error) => log({
    'type': 'error',
    'kind': schemaMark,
    'attempt': attempt,
    'detail': error.message,
  });
  try {
    return await session.ask(prompt);
  } on SessionError catch (error) {
    if (!_isRetried(error)) rethrow;
    failed(1, error);
  }
  try {
    return await session.ask('$_again\n\n$prompt');
  } on SessionError catch (error) {
    if (!_isRetried(error)) rethrow;
    failed(2, error);
    throw const RequestError(
      .freeUnavailable,
      'the free model gave no valid answer twice; try again',
      mayRetry: true,
    );
  }
}
