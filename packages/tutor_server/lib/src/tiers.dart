/// Which model does which job (kuhy, 2026-11-21 and 2026-12-24).
///
/// Opus writes each card and judges the rules; Sonnet does all that the learner
/// repeats. There is no weaker model in reserve: a draft that Opus cannot write
/// fails and is tried again.
library;

/// The model of the live tutor.
const tutorModel = 'claude-sonnet-5-5';

/// So long one turn may take.
const turnPatience = Duration(minutes: 4);

/// A model, how hard it thinks and how long one turn may take.
class Tier {
  /// The tier [name] of the log.
  const new(this.name, this.model, this.patience);

  /// Its name in the log.
  final String name;

  /// The model.
  final String model;

  /// The longest turn.
  final Duration patience;

  /// Each tier thinks as hard as this.
  String get effort => 'high';
}

/// Writes the cards.
const draftTier = Tier('draft', 'claude-opus-5-6', Duration(minutes: 30));

/// Writes the outline of a module: which questions to ask.
const outlineTier = Tier('outline', 'claude-opus-5-6', Duration(minutes: 30));

/// All that comes again and again: the tutor, plans, profiles.
const repeatTier = Tier('repeat', tutorModel, turnPatience);
