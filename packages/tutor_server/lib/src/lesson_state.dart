/// What the page of a lesson draws.
library;

import 'dart:math';

import 'package:tutor_server/src/card_source.dart' show CardSource;
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/deck.dart';
import 'package:tutor_server/src/lesson_pay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// The state of the lesson about [card] of [source]: its [talk], and what
/// [pay] knows of the day. Without a talk nothing is live.
Json lessonState(
  LessonPay pay,
  CardSource source,
  Conversation? talk,
  DeckCard? card,
) {
  final now = pay.clock.time;
  final target = pay.credit.ledger.targetMinutes(now);
  final receipts = talk?.receipts ?? const <Json>[];
  return {
    'session_id': talk?.sessionId ?? '',
    'card': card == null ? null : {'id': card.id, 'front': card.front},
    'messages': talk?.messages ?? const <Json>[],
    'clock': talk?.clock.snapshot(now) ?? const <String, Object?>{},
    'credited_minutes': min(pay.minutesToday, target),
    'session_credited_minutes': receiptMinutes(receipts),
    'target_minutes': target,
    'receipts': receipts,
    'mastered': source.mastered(),
    'check_open': talk?.check.isOpen ?? false,
    'card_done': talk?.isCardDone ?? false,
  };
}
