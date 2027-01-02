/// The past sessions, from their transcripts. Nothing here pays or writes.
library;

import 'dart:io';

import 'package:tutor_core/tutor_core.dart' show isSessionId;
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/session_replay.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/transcript_start.dart';
import 'package:tutor_server/src/unit_credit.dart';

/// The subject of a transcript from before there were any.
const defaultSubject = 'automation';

/// What a view needs besides the transcript, as it is now.
class HistoryView {
  /// With the state of the decks and the sessions.
  const new({
    required this.fronts,
    required this.live,
    required this.done,
    required this.archived,
  });

  /// The front of each card, by id.
  final Map<String, String> fronts;

  /// The id of the live session; empty for none.
  final String live;

  /// The cards that are done.
  final Set<String> done;

  /// The sessions that he hid.
  final Set<String> archived;

  /// What the list of sessions shows of [talk].
  Json listed(Conversation talk) {
    final id = talk.sessionId;
    final isLive = id == live;
    // Without an answer there is nothing to come back to.
    final isEmpty =
        !isLive && !talk.messages.any((one) => one['role'] == 'learner');
    return {
      'session_id': id,
      'live': isLive,
      'archived': isEmpty || (!isLive && archived.contains(id)),
      'auto_archived': isEmpty,
      'stopped': talk.isStopped,
      'cards': _cards(talk),
      'active_seconds': talk.clock.activeSeconds,
      'credited_minutes': receiptMinutes(talk.receipts),
    };
  }

  /// `done` is how the card is now, `done_here` whether this session did it.
  List<Json> _cards(Conversation talk) => [
    for (final card in {...talk.cards})
      {
        'id': card,
        'front': fronts[card] ?? card,
        'done': done.contains(card),
        'done_here': talk.cardsDone.contains(card),
      },
  ];
}

/// The newest session of [subject] in [store], if it is open; else null. [done]
/// has the session that taught each card.
///
/// Open is one that was not stopped and whose card is not done, or was done in
/// it: then it offers the next card. Only the newest counts: after it the way
/// on is the next card, not some older session that was left.
File? openTranscript(
  Store store,
  String subject, {
  required Map<String, String> done,
  required void Function(String) warn,
}) {
  for (final file in transcriptsIn(store.sessions).reversed) {
    final name = file.uri.pathSegments.last;
    final id = name.substring(0, name.length - '.jsonl'.length);
    if (!isSessionId(id)) continue;
    if ((transcriptSubject(file, warn: warn) ?? defaultSubject) != subject) {
      continue;
    }
    final replay = SessionReplay.of(file, warn: warn);
    if (replay == null) continue;
    final talk = replay.conversation;
    final isElsewhere = switch (replay.phone) {
      // The phone has it still: its lines would be refused.
      final phone? => phone.isTeaching,
      // This is the phone, and the PC has it now.
      null => readTranscript(
        file,
        warn: warn,
      ).any((event) => event['type'] == handover),
    };
    final isOpen = (done[talk.cardId] ?? id) == id;
    return isElsewhere || talk.isStopped || !isOpen ? null : file;
  }
  return null;
}
