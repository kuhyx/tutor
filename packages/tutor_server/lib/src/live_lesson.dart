/// The lesson that runs, and the clock of the server.
library;

import 'dart:math';

import 'package:tutor_server/src/card_changes.dart';
import 'package:tutor_server/src/card_source.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/credit.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/session.dart';

/// A session with the model about one card.
typedef LiveLesson = ({
  TutorSession session,
  Conversation talk,
  DeckCard card,
  CardSource source,
});

/// The time; a driver of tests may skip ahead.
class LessonClock {
  /// Reads [now], in seconds.
  new(this.now);

  /// The time of the PC.
  final double Function() now;

  double _skipped = 0;

  /// The time of the lessons, in seconds.
  double get time => now() + _skipped;

  /// The same in ms, as the log of the cards has it.
  int get ms => (time * 1000).toInt();

  /// The day of the PC as in the name of a transcript.
  String get today => localDay(now()).day.replaceAll('-', '');

  /// Goes ahead by [seconds].
  void skip(double seconds) => _skipped += seconds < 0 ? 0 : seconds;
}

/// The id of a session that starts now; [random] keeps two of one second apart.
String newSessionId(LessonClock clock, Random random) {
  final time = DateTime.fromMillisecondsSinceEpoch(
    (clock.now() * 1000).floor(),
  );
  final hms = [
    time.hour,
    time.minute,
    time.second,
  ].map((part) => '$part'.padLeft(2, '0')).join();
  final mark = random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
  return '${clock.today}-$hms-$mark';
}

/// The card that [gone] opens; the next one when that is refused by now.
DeckCard cardAfter(
  LiveLesson lesson,
  Leave gone, {
  required void Function(String) warn,
}) {
  final (:source, :card, :talk, session: _) = lesson;
  if (gone.to.isNotEmpty) {
    try {
      return source.pick(gone.to, opened: card.topic.stem);
    } on RequestError catch (error) {
      warn('switch to ${gone.to} refused: $error');
    }
  }
  return source.pick(null, skip: talk.cardId);
}
