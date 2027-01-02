/// A short Python program whose output the learner must tell.
library;

/// One that is not checked yet: only a real run says what it prints.
class Snippet {
  /// About [topic]; [wrong] has what it does not print.
  const new(this.topic, this.code, this.wrong);

  /// The idea that it asks for.
  final String topic;

  /// The program.
  final String code;

  /// What a learner may take for its output.
  final List<String> wrong;
}
