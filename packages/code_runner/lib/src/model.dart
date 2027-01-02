/// What goes into a run and what comes out of it.
library;

/// How much of an output is kept, in bytes.
const int maxCapture = 64 * 1024;

/// How free the order of an answer is.
enum Order {
  /// Not at all.
  exact,

  /// The items of the list may come in any order.
  any,

  /// So may the items inside them.
  deep,
}

/// The sandbox, the language or the starter code cannot be used.
class RunnerError implements Exception {
  /// Because of [message].
  const new(this.message);

  /// Why.
  final String message;

  @override
  String toString() => message;
}

/// One example of a problem statement.
class Example {
  /// Number [n], with its [args] by name.
  const new(this.n, this.args, this.expected, [this.order = Order.exact]);

  /// Its number in the statement, from 1.
  final int n;

  /// What the solution is called with.
  final Map<String, Object?> args;

  /// What it must give back.
  final Object? expected;

  /// How free the order of the answer is.
  final Order order;
}

/// What a solution did with one example.
class CaseResult {
  /// For [example].
  const new(
    this.example, {
    this.actual,
    this.ok = false,
    this.stdout = '',
    this.error,
    this.ms = 0,
  });

  /// The example.
  final Example example;

  /// What the solution gave back.
  final Object? actual;

  /// Whether that is right.
  final bool ok;

  /// What it printed.
  final String stdout;

  /// Why there is no answer.
  final String? error;

  /// How long it took.
  final double ms;
}

/// What a program in the sandbox may use.
class Limits {
  /// Those of a solution, unless told otherwise.
  const new({
    this.seconds = 2,
    this.processes = 64,
    this.fileBytes = 1024 * 1024,
    this.openFiles = 256,
  });

  /// How long it may run.
  final double seconds;

  /// How many processes the user may have.
  final int processes;

  /// The size of its largest file.
  final int fileBytes;

  /// How many files it may have open.
  final int openFiles;
}

/// The first [most] characters of [text].
String headOfText(String text, int most) =>
    text.length <= most ? text : String.fromCharCodes(text.runes.take(most));
