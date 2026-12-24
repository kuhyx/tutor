/// A wait that keeps what was reported to it, for the tests of the code that
/// reports its steps.
library;

import 'package:tutor/util/load_steps.dart';

/// Records every report, also those that change nothing.
class SpyTrack extends LoadTrack {
  /// Creates the wait of [steps].
  new(super.steps);

  /// Every report, oldest first: the step, the part, of how many.
  final List<(LoadStep, int, int)> reports = [];

  /// The steps reported, each once, in the order they first came.
  List<LoadStep> get order => {for (final (s, _, _) in reports) s}.toList();

  /// The parts reported for [step], as (part, of).
  List<(int, int)> partsOf(LoadStep step) => [
    for (final (s, part, of) in reports)
      if (s == step) (part, of),
  ];

  @override
  void at(LoadStep step, {int part = 0, int of = 0}) {
    reports.add((step, part, of));
    super.at(step, part: part, of: of);
  }
}
