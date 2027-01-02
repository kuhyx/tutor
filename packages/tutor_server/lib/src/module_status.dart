/// What holds a module back, from its cards and the log
/// (`DOCS-contract-module-state.md`).
///
/// A module is done when it has a live card and each live card is taught. It
/// turns done only once each of them was also reviewed since it was taught.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/records.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';
import 'package:tutor_server/src/transcript_start.dart';

/// The cards of one module. Each id is in one list at most, besides [live].
class CardStatus {
  /// The cards that are not suspended.
  final List<String> live = [];

  /// Not taught, or by the phone alone.
  final List<String> untaught = [];

  /// Taught and never reviewed.
  final List<String> unreviewed = [];

  /// As [unreviewed], but flagged: it needs an edit, not a review.
  final List<String> flagged = [];

  /// As [unreviewed], but he asked for help with it, which the tutor owes.
  final List<String> help = [];

  /// There is a live card, and each one is taught.
  bool get isDone => live.isNotEmpty && untaught.isEmpty;

  /// Done, and no card waits for its first review.
  bool get isReady => isDone && unreviewed.isEmpty;

  /// Why the module is held; empty when it is ready.
  String get why {
    if (live.isEmpty) return 'no live card';
    String ids(String what, List<String> cards) => '$what: ${cards.join(', ')}';
    return [
      if (untaught.isNotEmpty) '${untaught.length} untaught',
      if (unreviewed.isNotEmpty) ids('taught with 0 reviews', unreviewed),
      if (flagged.isNotEmpty) ids('flagged with 0 reviews', flagged),
      if (help.isNotEmpty) ids('help asked, 0 reviews', help),
    ].join('; ');
  }

  /// The lists that leetcode-guard shows.
  Json get held => {
    'untaught': untaught,
    'unreviewed': unreviewed,
    'flagged': flagged,
    'help': help,
  };
}

/// The sessions in which he asked for help with a card of one subject: their
/// ids, and the last time in ms for each card.
typedef HelpAsked = ({Set<String> sessions, Map<String, int> cards});

Iterable<Json> _starts(Directory sessions, void Function(String) warn) sync* {
  if (!sessions.existsSync()) return;
  final files = [
    for (final file in sessions.listSync())
      if (file.path.endsWith('.jsonl')) file.path,
  ]..sort(compareByCodePoint);
  for (final path in files) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    final line = firstLineOf(File(path));
    final Object? first;
    try {
      first = pythonJsonDecode(line.isEmpty ? '{}' : line);
    } on FormatException catch (error) {
      warn('held: $name has a bad first line: $error');
      continue;
    }
    if (first case {'type': 'start'}) {
      yield {
        ...first as Json,
        'sid': name.substring(0, name.length - '.jsonl'.length),
      };
    }
  }
}

/// The sessions of [subject] that began as help with a card.
HelpAsked helpAsked(
  Directory root,
  String subject, {
  required void Function(String) warn,
}) {
  final asked = (sessions: <String>{}, cards: <String, int>{});
  for (final start in _starts(Directory('${root.path}/sessions'), warn)) {
    if (start['struggle'] != true || start['subject'] != subject) continue;
    asked.sessions.add(start['sid']! as String);
    if (start case {
      'logged_at': final String logged,
      'card': final String id,
    }) {
      final at = DateTime.parse(logged).millisecondsSinceEpoch;
      asked.cards.update(id, (old) => max(old, at), ifAbsent: () => max(0, at));
    }
  }
  return asked;
}

/// Each module of the plan of [subject] with its cards. An archived subject
/// counts too: to hide it takes back nothing that he learned.
Map<String, CardStatus> cardStatuses(SubjectStore store, String subject) {
  final out = <String, CardStatus>{
    for (final module in store.plan(subject)?.modules ?? const <Module>[])
      module.id: CardStatus(),
  };
  final log = LearningLog(store.root, warn: store.warn);
  final fold = foldEvents([
    for (final event in log.read())
      if (event['s'] == subject) event,
  ]);
  final asked = helpAsked(store.root, subject, warn: store.warn);
  final cards = store.cards(subject);
  for (final id in cards.keys.toList()..sort(compareByCodePoint)) {
    final card = cards[id]!;
    final status = out[card.module];
    if (card.isSuspended || status == null) continue;
    status.live.add(id);
    _listOf(status, id, card, fold.card(subject, id), asked)?.add(id);
  }
  return out;
}

/// The list of [status] that holds the card; null for a reviewed one.
List<String>? _listOf(
  CardStatus status,
  String id,
  CardRecord card,
  CardFold state,
  HelpAsked asked,
) {
  if (!state.taught || state.phone) return status.untaught;
  if (state.reviews.isNotEmpty) return null;
  if (state.flagRevs.contains(card.rev)) return status.flagged;
  final isHelped =
      asked.sessions.contains(state.session) ||
      (asked.cards[id] ?? -1) >= state.taughtAt!;
  return isHelped ? status.help : status.unreviewed;
}
