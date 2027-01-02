/// The note that gives a new process of the model the talk so far.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/turn.dart';

/// Why the process is new: the app restarted.
const restartedHead =
    '[app] The tutor app restarted in the middle of this session, so you are '
    'a fresh process.';

/// The words of the learner in a fence, so that they cannot pose as orders. A
/// closing tag in them is broken, as it would end the fence.
String fenceLearner(String text) =>
    '<learner>\n${text.replaceAll('</learner', '< /learner')}\n</learner>';

/// The talk in [messages] about the last card; [head] says why the process is
/// new. It was never told of the cards before.
String primer(List<Json> messages, {String head = restartedHead}) {
  final from = messages.lastIndexWhere((one) => one['role'] == 'card') + 1;
  final talk = messages.skip(from).map(_said).join('\n\n');
  return '$head Below is the whole conversation so far, oldest first. '
      'Carry on as the same tutor from the last TUTOR message: do not greet '
      'again, restart the card or re-ask questions already answered. The '
      "learner's newest message follows the transcript.\n"
      '<transcript>\n$talk\n</transcript>';
}

String _said(Json message) {
  final text = pythonStrOf(message['text'] ?? '');
  if (message['role'] == 'learner') {
    final where = message['device'] == Device.phone.name ? ' (on a phone)' : '';
    return 'LEARNER$where:\n${fenceLearner(text)}';
  }
  // The questions are boxes on the page, not in the text.
  final boxes = askedIn(message).map((question) => '\n- $question').join();
  return 'TUTOR:\n$text${boxes.isEmpty ? '' : '\nQuestions:$boxes'}';
}

/// Gives the next call the talk once for each death of the model: [restarts]
/// counts them. A second death before the answer still sends one copy.
void reprime(Conversation talk, int restarts) {
  if (restarts <= talk.resumed.restartsSeen) return;
  talk.resumed.restartsSeen = restarts;
  if (talk.messages.isNotEmpty) talk.resumed.note = primer(talk.messages);
}
