/// The FSRS rating, 1..4 on the wire. Review offers two ([Grade.choices]).
library;

/// FSRS rating.
enum Grade {
  /// Forgot.
  again(1),

  /// Recalled with effort (old reviews only: no longer offered).
  hard(2),

  /// Recalled.
  good(3),

  /// Trivial (old reviews only: no longer offered).
  easy(4);

  new(this.value);

  /// Wire value 1..4.
  final int value;

  /// The ratings a review offers, in key order: not good (it comes again) or
  /// good (kuhy, 2026-12-30). The wire keeps 1 and 3, so old logs still fold.
  static const List<Grade> choices = [again, good];

  /// The digit that picks this rating: its place in [choices], from 1.
  int get digit => choices.indexOf(this) + 1;

  /// Parses 1..4.
  static Grade parse(int v) => values.firstWhere(
    (g) => g.value == v,
    orElse: () => throw FormatException('rating $v not in 1..4'),
  );
}
