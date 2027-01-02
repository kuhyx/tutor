/// Runs the code of a learner in a sandbox and compares what it gives back.
library;

export 'src/examples.dart' show parseExamples;
export 'src/model.dart'
    show CaseResult, Example, Limits, Order, RunnerError, headOfText;
export 'src/run.dart' show runExamples;
export 'src/sandbox.dart' show Box, BoxResult;
export 'src/script.dart' show ScriptResult, runScript;
export 'src/starter.dart' show Entry, extractStarter, parseStarter;
