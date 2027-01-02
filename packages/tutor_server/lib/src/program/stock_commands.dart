/// The commands that make tasks and cards ahead of time.
library;

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/mock/paper_maker.dart';
import 'package:tutor_server/src/mock/paper_store.dart';
import 'package:tutor_server/src/mock/questions.dart';
import 'package:tutor_server/src/mock/sql_tasks.dart';
import 'package:tutor_server/src/program/tutor_command.dart';
import 'package:tutor_server/src/sql/card_seeder.dart';
import 'package:tutor_server/src/sql/pack/pack.dart';

/// `sql-cards`.
class SqlCardsCommand extends TutorCommand {
  /// At [place].
  new(super.place) {
    argParser.addOption('subject', help: 'the subject that gets them');
  }

  @override
  String get name => 'sql-cards';

  @override
  String get description => 'Add the SQL cards that are in the program.';

  @override
  Future<int> act() async {
    final done = await CardSeeder(
      parts.all,
      parts.desk.query,
      subject: textOf('subject') ?? sqlSubject,
    ).addAll();
    say(pythonJsonEncode(done.toJson(), indent: 1));
    return done.skipped.isEmpty ? 0 : 1;
  }
}

/// `sql-pack`.
class SqlPackCommand extends TutorCommand {
  /// At [place]; `--data` is the folder of the drills.
  new(super.place) : super(folder: 'SQL_DRILLS_DATA');

  @override
  String get name => 'sql-pack';

  @override
  String get description => 'Save the SQL drills that are in the program.';

  @override
  Future<int> act() async => await savePack(parts.desk, say) == 0 ? 0 : 1;
}

/// `mock-prebuild [N]`.
class MockCommand extends TutorCommand {
  /// At [place].
  new(super.place);

  @override
  String get name => 'mock-prebuild';

  @override
  String get description => 'Make N mock tests ahead of time; 3 if not said.';

  @override
  String get invocation => 'tutor mock-prebuild [N]';

  @override
  (int, int) get words => (0, 1);

  @override
  Future<int> act() async {
    final count = switch (rest) {
      [final said] => int.tryParse(said) ?? 0,
      _ => 3,
    };
    if (count < 1) usageException('N must be at least 1');
    final root = parts.data;
    final maker = PaperMaker(
      PaperStore(root, warn: parts.warn),
      Questions(root, warn: parts.warn),
      SqlTasks(parts.desk, warn: parts.warn),
    );
    for (var made = 0; made < count; made++) {
      final watch = Stopwatch()..start();
      final id = await maker.stock(DateTime.now().millisecondsSinceEpoch);
      final seconds = watch.elapsedMilliseconds / 1000;
      say('ready $id ${seconds.toStringAsFixed(1)}s');
    }
    return 0;
  }
}
