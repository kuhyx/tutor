/// Picks an interrupted session up from its transcript after a restart.
///
/// All that the engine keeps in memory comes from `sessions/<id>.jsonl`: the
/// messages, the check, the receipts, and the clock, which runs again event by
/// event at the logged times. The model itself cannot go on, so its next call
/// starts with a note of the talk (`primer.dart`). A `stop` ends the session:
/// it is replayed for the history but never resumed, unless a later
/// `follow_up_open` opened it again.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/choices.dart';
import 'package:tutor_server/src/clock.dart';
import 'package:tutor_server/src/clock_events.dart';
import 'package:tutor_server/src/conversation.dart';
import 'package:tutor_server/src/delivery.dart';
import 'package:tutor_server/src/figure.dart';
import 'package:tutor_server/src/phone_mark.dart';
import 'package:tutor_server/src/shader.dart';
import 'package:tutor_server/src/store.dart';

/// The newest transcript in [sessions] of a day (`YYYYMMDD`); null for none.
///
/// One that the phone still teaches is not for this PC to go on with, so it
/// never hides the open card of the PC.
File? latestTranscript(
  Directory sessions,
  String day, {
  required void Function(String) warn,
}) {
  return transcriptsIn(
    sessions,
    '$day-',
  ).reversed.where((file) => !isOnPhone(file, warn: warn)).firstOrNull;
}

/// The transcripts in [sessions] whose names start with [head], oldest first.
List<File> transcriptsIn(Directory sessions, [String head = '']) => [
  if (sessions.existsSync())
    for (final file in sessions.listSync().whereType<File>())
      if (file.uri.pathSegments.last case final name
          when name.startsWith(head) && name.endsWith('.jsonl'))
        file,
]..sort((a, b) => compareByCodePoint(a.path, b.path));

/// Whether [transcript] was taught on the phone and never given to this PC.
bool isOnPhone(File transcript, {required void Function(String) warn}) {
  final mark = PhoneMark.of(readTranscript(transcript, warn: warn));
  return mark != null && !mark.isHandedOver;
}

/// The events of a transcript. [warn] gets each line that a kill cut short:
/// all before it stands.
List<Json> readTranscript(File file, {required void Function(String) warn}) =>
    eventsIn(file.readAsStringSync(), file.path, warn: warn);

/// The events in [text], a part of the transcript [name].
List<Json> eventsIn(
  String text,
  String name, {
  required void Function(String) warn,
}) {
  final events = <Json>[];
  for (final (at, line) in text.split('\n').indexed) {
    if (line.isEmpty) continue;
    try {
      if (pythonJsonDecode(line) case final Json event) events.add(event);
    } on FormatException catch (error) {
      warn('$name:${at + 1} skipped, not JSON: $error');
    }
  }
  return events;
}

/// When [event] happened, in seconds: the time of the engine if it is there,
/// else the stamp of the log, which has whole seconds.
double eventTime(Json event) => event.containsKey('t')
    ? (event['t']! as num).toDouble()
    : secondsOf(DateTime.parse(event['logged_at']! as String));

String _text(Json event, String key) => pythonStrOf(event[key] ?? '');

/// What the engine had in memory, from one transcript.
class SessionReplay {
  new _(this.conversation, this.phone);

  /// From [file]; null when nothing in it can be resumed.
  ///
  /// A message of the learner without an answer is left out: its request
  /// failed, and the page still has the text.
  static SessionReplay? of(File file, {required void Function(String) warn}) {
    final events = readTranscript(file, warn: warn);
    final start = events.where((one) => one['type'] == 'start').firstOrNull;
    if (start == null) return null;
    final phone = PhoneMark.of(events);
    final name = file.uri.pathSegments.last;
    final replay = SessionReplay._(
      Conversation(
        sessionId: name.substring(0, name.lastIndexOf('.')),
        cardId: _text(start, 'card'),
        clock: EngagementClock(
          carryIn: (start['carry_in'] as num? ?? 0).toDouble(),
          busy: phone?.blocked ?? const [],
        ),
      ),
      phone,
    );
    for (final event in events) {
      replay._take(event, warn);
    }
    if (replay.conversation.messages.isEmpty) return null;
    replay.units.addAll(replay.conversation.clock.readyBlocks());
    return replay;
  }

  /// The session as it was.
  final Conversation conversation;

  /// Each active minute of it. The ledger knows which of them are paid.
  final List<BlockReady> units = [];

  /// The part of the phone; null for a session of this PC.
  final PhoneMark? phone;

  Json? _pending;

  /// When the last message was sent, if it has no answer. A restart excuses
  /// only such a one.
  double? get pendingAt => switch (_pending) {
    null => null,
    final pending => eventTime(pending),
  };

  void _take(Json event, void Function(String) warn) {
    switch (event['type']) {
      case 'learner':
        _pending = event;
        if (pythonTruthOf(event['follow_up'])) {
          conversation.resumed.isFollowUp = true;
        }
      case 'tutor':
        _takeTutor(event, warn);
        _pending = null;
      case 'next_card':
        // A reply that failed belongs to the card that is left.
        _pending = null;
        // Without a divider the next card has a session of its own.
        if (event['ui'] case final Json divider when divider.isNotEmpty) {
          conversation.switchCard(_text(event, 'card'), _text(divider, 'text'));
        }
      case 'stop':
        conversation.isStopped = true;
        _pending = null;
      case 'follow_up_open':
        _pending = null;
        conversation.reopen(eventTime(event));
      case 'card_done_manual':
        conversation.setDone(
          _text(event, 'card'),
          isDone: pythonTruthOf(event['done']),
        );
      case 'resume':
        _takeRestart(event);
      case 'credit':
        conversation.receipts.add({
          for (final MapEntry(:key, :value) in event.entries)
            if (key != 'type' && key != 'logged_at') key: value,
        });
    }
  }

  void _takeRestart(Json event) {
    final clock = conversation.clock;
    if (event.containsKey('pending_at')) {
      clock.serverRestarted(
        eventTime(event),
        pendingAt: (event['pending_at'] as num?)?.toDouble(),
      );
    } else {
      // Before 2026-10-20 each restart was excused.
      clock.excuseRestart(eventTime(event));
    }
  }

  /// A turn of the tutor, with the message that it answered.
  void _takeTutor(Json event, void Function(String) warn) {
    final turn = event['turn'] as Json? ?? const {};
    final at = eventTime(event);
    if (_pending case final pending?) {
      final text = _text(pending, 'text');
      conversation.clock.userReply(
        eventTime(pending),
        text,
        isLowEffort: pythonTruthOf(turn['low_effort']),
      );
      conversation.messages.add(
        learnerMessage(text, isPhone: pending['device'] == Device.phone.name),
      );
      conversation.resumed.answeredId = _text(pending, 'msg_id');
    }
    conversation.clock.tutorMessage(at);
    conversation.applyChecks(turn, at);
    final shown = switch (event['ui']) {
      final Json ui when ui.isNotEmpty => ui,
      _ => _pageOf(turn, warn),
    };
    // An old one has no choices under any question.
    shown.putIfAbsent(
      'choices',
      () => alignChoices(_asksOf(shown).length, null),
    );
    if (pythonTruthOf(turn['card_done']) || pythonTruthOf(shown['card_done'])) {
      conversation.markCardDone();
    }
    conversation.messages.add(shown);
  }
}

List<Object?> _asksOf(Json message) =>
    message['questions'] as List<Object?>? ?? const [];

/// The message of the page for a [turn] that was logged before `ui` was. Its
/// pictures are lost.
Json _pageOf(Json turn, void Function(String) warn) {
  final questions = _asksOf(turn);
  return {
    'role': 'tutor',
    'text': turn['message'] ?? '',
    'questions': [...questions],
    'choices': alignChoices(questions.length, turn['choices']),
    'low_effort': pythonTruthOf(turn['low_effort']),
    'check': turn['check'],
    'check_result': turn['check_result'],
    'images': const <Object?>[],
    'diagrams': const <Object?>[],
    'shader': ?cleanShader(turn['shader'], warn: warn),
    'figure': ?checkFigure(turn['figure'], warn: warn).$1,
  };
}
