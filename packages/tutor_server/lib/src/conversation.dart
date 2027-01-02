/// What the engine keeps of one session, and what a resume builds again.
///
/// The live engine and the replay of a transcript both use it, so the rules of
/// a check and of a card are here once.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/store.dart';

/// A check is graded so many times: "not yet" earns one more explanation and a
/// second try, then it is closed.
const maxCheckAttempts = 2;

const _dropped =
    'Your check last turn was NOT opened: that check already had its '
    '$maxCheckAttempts attempts and is closed. Do not pose it again; teach '
    'the gap briefly and move on.';

/// The check of the current card.
class CheckState {
  /// Whether an answer to it is awaited.
  bool isOpen = false;

  /// How many were passed on this card.
  int passed = 0;

  /// How many were failed on this card. A weak model that passes one later
  /// still grades these.
  int failed = 0;

  /// The active seconds when the last one was graded.
  double mark = 0;

  /// Which answer of the open check is awaited, from 1; else 0.
  int attempt = 0;

  /// What the open one is about.
  String concept = '';
}

/// What outlives a restart of the model or of the server.
class Resumption {
  /// The transcript that the next call of the model starts with.
  String note = '';

  /// So many restarts of the model were already told to the new one.
  int restartsSeen = 0;

  /// The id of the last message that was answered: one that is sent again after
  /// a lost connection is not asked twice.
  String answeredId = '';

  /// Whether the learner only asks on, after the card is done.
  bool isFollowUp = false;
}

/// The messages, receipts, check and notes of the live session.
class Conversation {
  /// A session on its first card.
  new({required this.sessionId, required this.cardId, required this.clock})
    : cards = [cardId];

  /// Its id.
  final String sessionId;

  /// The card that is taught now.
  String cardId;

  /// Counts the time that earns.
  final EngagementClock clock;

  /// What the page shows, in order.
  List<Json> messages = [];

  /// What was paid.
  List<Json> receipts = [];

  /// The check of this card.
  final check = CheckState();

  /// What the app tells the model with the next message.
  List<String> notes = [];

  /// What outlives a restart.
  final resumed = Resumption();

  /// Whether the card is finished and the learner has to go on or stop.
  bool isCardDone = false;

  /// Whether the learner ended the session. It comes back only with [reopen].
  bool isStopped = false;

  /// Each card of this session, in order.
  final List<String> cards;

  /// The finished ones.
  final List<String> cardsDone = [];

  /// Whether the learner only asks on, after the card is done.
  bool get isFollowUp => resumed.isFollowUp;

  /// The tutor asked a check.
  void poseCheck() {
    clock.checkPosed();
    check.isOpen = true;
  }

  /// The open check was graded at [at].
  void resolveCheck(double at, {required bool isPassed}) {
    clock.checkResult(at, isPassed: isPassed);
    check
      ..isOpen = false
      ..mark = clock.activeSeconds
      ..passed += isPassed ? 1 : 0
      ..failed += isPassed ? 0 : 1;
  }

  /// Takes the grade of a [turn] and then the check that it asks.
  ///
  /// False when that check was refused: the page must not show it. After "not
  /// yet" on the first try the same turn may ask the question again. A pass or
  /// a second failure closes the check, and a check in that failed turn would
  /// be a third try. A grade with no open check counts, but earns no retry.
  bool applyChecks(Json turn, double at) {
    final prior = check.attempt;
    final result = turn['check_result'] as Json?;
    final isPassed = result != null && pythonTruthOf(result['passed']);
    final isFailedOpen = result != null && check.isOpen && !isPassed;
    if (result != null) {
      resolveCheck(at, isPassed: isPassed);
      check.attempt = 0;
    }
    final posed = turn['check'] as Json?;
    if (posed == null) return true;
    final isRetry = isFailedOpen && prior < maxCheckAttempts;
    if (isFailedOpen && !isRetry) {
      notes.add(_dropped);
      return false;
    }
    poseCheck();
    check
      ..concept = posed.containsKey('concept')
          ? pythonStrOf(posed['concept'])
          : ''
      ..attempt = switch (check.attempt) {
        _ when isRetry => prior + 1,
        < 1 => 1,
        final attempt => attempt,
      };
    return true;
  }

  /// Finishes the card; true the first time, so that it is recorded once.
  bool markCardDone() {
    final isFirst = !isCardDone;
    isCardDone = true;
    if (!cardsDone.contains(cardId)) cardsDone.add(cardId);
    return isFirst;
  }

  /// The learner says himself whether [card] is done.
  void setDone(String card, {required bool isDone}) {
    if (isDone && cards.contains(card) && !cardsDone.contains(card)) {
      cardsDone.add(card);
    }
    // Who only asks on stays at the end of the card.
    if (card == cardId && (isDone || !isFollowUp)) isCardDone = isDone;
  }

  /// Opens a finished session at [at] for more questions. The time since then
  /// earns nothing.
  void reopen(double at) {
    isStopped = false;
    resumed.isFollowUp = true;
    check
      ..isOpen = false
      ..attempt = 0;
    clock.reopened(at);
  }

  /// Goes on to the next card and gives the line that the page shows there.
  ///
  /// The clock goes on. All that belongs to a card starts again, and so does
  /// the count of restarts: the new model never saw the old card.
  Json switchCard(String card, String front) {
    cardId = card;
    cards.add(card);
    clock.checkDropped();
    check
      ..isOpen = false
      ..attempt = 0
      ..passed = 0
      ..failed = 0
      ..mark = clock.activeSeconds;
    isCardDone = false;
    notes = [];
    resumed
      ..note = ''
      ..restartsSeen = 0;
    final divider = <String, Object?>{
      'role': 'card',
      'text': front,
      'card_id': card,
    };
    messages.add(divider);
    return divider;
  }
}
