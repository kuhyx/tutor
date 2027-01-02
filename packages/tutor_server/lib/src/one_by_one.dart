/// Runs one thing after the other.
library;

/// A queue: what is given to [run] starts when all before it has ended.
class OneByOne {
  Future<void> _last = Future.value();

  /// Runs [body] after the others. Only its caller gets its error.
  Future<T> run<T>(Future<T> Function() body) {
    final done = _last.then((_) => body());
    _last = done.then<void>((_) {}, onError: (_) {});
    return done;
  }
}
