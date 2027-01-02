/// What each operation on the subjects works with, so that a test can put its
/// own clock, models and pages in the place of the real ones.
library;

import 'dart:io';
import 'dart:math';

import 'package:tutor_core/tutor_core.dart' hide Json;
import 'package:tutor_server/src/card_paths.dart';
import 'package:tutor_server/src/learning_fold.dart';
import 'package:tutor_server/src/learning_log.dart';
import 'package:tutor_server/src/model_call.dart';
import 'package:tutor_server/src/module_state.dart';
import 'package:tutor_server/src/sources.dart';
import 'package:tutor_server/src/theory_phase.dart';
import 'package:tutor_server/src/wiki.dart';

/// The id of this PC: the one in [file], which is written once. The worker of
/// the relay reads the same file.
String deviceIdOf(File file, {Random? random}) {
  if (file.existsSync()) {
    final known = file.readAsStringSync().trim();
    if (known.isNotEmpty) return known;
  }
  final chance = random ?? Random.secure();
  final bytes = [for (var at = 0; at < 16; at++) chance.nextInt(256)];
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  final hex = [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
      .join();
  final made = [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('$made\n');
  return made;
}

/// The models by what they write.
class CurriculumModels {
  /// [repeat] for all that the learner repeats, [draft] for cards, [outline]
  /// for the plan of the cards of a module, [ask] for all else, and [orLocal]
  /// for a talk.
  const new({
    required this.ask,
    required this.repeat,
    required this.draft,
    required this.outline,
    required this.orLocal,
  });

  /// The ones of the server.
  factory of(ModelCalls calls) => CurriculumModels(
    ask: calls.ask,
    repeat: calls.repeat,
    draft: calls.draft,
    outline: calls.outline,
    orLocal: calls.askOrLocal,
  );

  /// For what has no model of its own.
  final AskModel ask;

  /// For what is asked often.
  final AskModel repeat;

  /// For cards; never in the place of another.
  final AskModel draft;

  /// For the outline of a module.
  final AskModel outline;

  /// For a talk, by the model of this PC too. With the name of that one, if it
  /// answered.
  final AskOrLocal orLocal;
}

/// The subjects of one data folder, with the clock, the models and the pages.
class Curriculum {
  /// In the folder of [state]; [clock] gives the time in ms.
  new({
    required this.state,
    required this.clock,
    required this.models,
    required this.wiki,
    required this.phase,
    String? device,
  }) : device = device ?? deviceIdOf(File('${state.root.path}/device_id'));

  /// The folder and the files for the guard.
  final LearnedState state;

  /// The time in ms.
  final int Function() clock;

  /// Who writes.
  final CurriculumModels models;

  /// Where the sources come from.
  final Wiki wiki;

  /// What the guard of LeetCode lets be taught.
  final TheoryPhase phase;

  /// This PC.
  final String device;

  /// The texts that the cards quote.
  Sources get sources => wiki.sources;

  /// Gets what goes to the log of the service.
  void Function(String) get warn => state.warn;

  /// The subjects; a write also tells the guard.
  late final WatchedStore subjects = WatchedStore(state, clock);

  /// The log; a new event also tells the guard.
  late final WatchedLog log = WatchedLog(state, clock);

  /// Makes the events of this PC.
  late final EventMaker events = EventMaker(device, UlidGenerator(now: clock));

  /// How to question him about a card.
  late final CardPaths paths = CardPaths(subjects, models.draft);

  /// What the log says now, without the hidden subjects.
  Fold fold() {
    final events = log.read();
    return foldEvents(events)..leaveOut(archivedSubjects(events));
  }

  /// The subjects that are hidden now.
  Set<String> archived() => archivedSubjects(log.read());
}
