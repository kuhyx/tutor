/// Which flagged cards still wait for a fix.
///
/// A flag on the newest version of a live card is open until a fix has tried
/// it. Its id then goes to `redraft/auto.json`, also when the fix did not help,
/// so that none goes on for ever. A new flag on the card is open again. A run
/// of `redraft` that had the module has read the flags from before its start.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/card_record.dart';
import 'package:tutor_server/src/curriculum.dart';
import 'package:tutor_server/src/store.dart';
import 'package:tutor_server/src/subject_store.dart';

/// The open flags of one card.
class Flagged {
  /// On [card] of the module [module] of [subject].
  new(this.subject, this.module, this.card);

  /// The subject.
  final String subject;

  /// Its module.
  final String module;

  /// The id of the card.
  final String card;

  /// The ids of the flags.
  final List<String> ids = [];

  /// What he wrote with each.
  final List<String> reasons = [];

  /// The modules that the model was shown.
  Set<String> shownModules = {};

  /// The subjects that it was shown.
  Set<String> shownSubjects = {};
}

/// The flags of the cards, and which of them were tried.
class FlagScan {
  /// In the log of [all].
  const new(this.all);

  /// The subjects.
  final Curriculum all;

  /// The folder of the runs of `redraft`.
  Directory get folder => Directory('${all.state.root.path}/redraft');

  File get _file => File('${folder.path}/auto.json');

  /// The ids of the flags that a fix has tried.
  Set<String> tried() => switch (readJson(_file)) {
    {'tried': final List<Object?> ids} => {...ids.map(pythonStrOf)},
    _ => {},
  };

  /// Notes that the flags [ids] were tried.
  void mark(Iterable<String> ids) => writeJson(_file, {
    'tried': [
      ...{...tried(), ...ids},
    ]..sort(compareByCodePoint),
  });

  /// The modules of the last run of `redraft`, and when it started (in ms).
  (Set<String>, int) _held() =>
      switch (readJson(File('${folder.path}/run.json'))) {
        {'units': final List<Object?> units} && final Json run => (
          {
            for (final unit in units.whereType<Json>())
              '${unit['subject']}/${unit['module']}',
          },
          run['started'] is int ? run['started']! as int : 0,
        ),
        _ => (const {}, 0),
      };

  /// The modules that a run of `redraft` still has to write, as
  /// `subject/module`.
  Set<String> waiting() => switch (readJson(File('${folder.path}/run.json'))) {
    {'units': final List<Object?> units} => {
      for (final unit in units.whereType<Json>())
        if ((unit['state'] ?? 'pending') == 'pending')
          '${unit['subject']}/${unit['module']}',
    },
    _ => const {},
  };

  /// The cards with an open flag, in the order of their first one.
  List<Flagged> open() {
    final done = tried();
    final (held, started) = _held();
    final live = <String, Map<String, CardRecord>>{
      for (final subject in all.subjects.subjects())
        if (all.subjects.plan(subject)?.isApproved ?? false)
          subject: all.subjects.cards(subject),
    };
    final found = <(String, String), Flagged>{};
    for (final event in all.log.read()) {
      if (event['k'] != 'flag' || done.contains(event['eid'])) continue;
      final (subject, id) = ('${event['s']}', '${event['c']}');
      final card = live[subject]?[id];
      if (card == null || card.isSuspended || event['rev'] != card.rev) {
        continue;
      }
      final wasRead = (event['at']! as int) < started;
      if (wasRead && held.contains('$subject/${card.module}')) continue;
      found.putIfAbsent((subject, id), () => Flagged(subject, card.module, id))
        ..ids.add(event['eid']! as String)
        ..reasons.add('${event['reason'] ?? ''}');
    }
    return [...found.values];
  }

  /// The open flags of the card [id] of [subject]; null when it has none.
  Flagged? ofCard(String subject, String id) => open()
      .where((one) => one.subject == subject && one.card == id)
      .firstOrNull;
}
