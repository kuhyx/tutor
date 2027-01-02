/// The program `tutor`: without a command it serves, else it does that one.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:tutor_server/src/program/gate_command.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/program/report_commands.dart';
import 'package:tutor_server/src/program/serve.dart';
import 'package:tutor_server/src/program/stock_commands.dart';
import 'package:tutor_server/src/program/subject_commands.dart';
import 'package:tutor_server/src/program/tutor_command.dart';
import 'package:tutor_server/src/web/local_server.dart';

class _Runner extends CommandRunner<int> {
  new(this.place)
    : super('tutor', 'Serve the tutor on this PC, or run one command.') {
    argParser
      ..addOption('port', defaultsTo: '$defaultPort', help: 'serve here')
      ..addFlag(
        'simulate-time',
        negatable: false,
        help: 'let a message move the clock ahead (scripted runs only)',
      )
      ..addFlag(
        'fresh',
        negatable: false,
        help: 'do not go on with the last session of today',
      )
      ..addFlag(
        'relay',
        defaultsTo: place.environment['TUTOR_RELAY'] == '1',
        help: 'also serve the phone (TUTOR_RELAY=1)',
      );
    [
      RegenerateCommand(place),
      SqlCardsCommand(place),
      SqlPackCommand(place),
      MockCommand(place),
      SubjectCommand(place),
      MergeCommand(place),
      ReshapeCommand(place),
      ReviewDueCommand(place),
      PostmortemCommand(place),
      ApplyCommand(place),
      ModuleStateCommand(place),
      CoverageCommand(place),
      DrawCommand(place),
      ForecastCommand(place),
      SignedStateCommand(place),
      GateCommand(place),
    ].forEach(addCommand);
  }

  final CommandPlace place;

  @override
  void printUsage() => place.say(usage);

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults.command != null || topLevelResults.flag('help')) {
      return await super.runCommand(topLevelResults);
    }
    if (topLevelResults.rest.isNotEmpty) {
      usageException('no command ${topLevelResults.rest.first}');
    }
    final port = int.tryParse(topLevelResults.option('port')!);
    if (port == null) usageException('--port is a number');
    return await serveTutor(
      TutorParts(
        environment: place.environment,
        repo: place.repo,
        warn: (line) => place.warn('${_timeNow()} $line'),
        isSimulated: topLevelResults.flag('simulate-time'),
      ),
      (
        port: port,
        isFresh: topLevelResults.flag('fresh'),
        hasRelay: topLevelResults.flag('relay'),
      ),
    );
  }
}

String _timeNow() => '${DateTime.now()}'.split('.').first;

/// Does what [arguments] say; gives the exit code: 2 for a wrong use.
Future<int> runTutor(
  List<String> arguments, {
  Map<String, String>? environment,
  Directory? repo,
  void Function(String line)? say,
  void Function(String line)? warn,
}) async {
  final place = CommandPlace(
    environment: environment ?? Platform.environment,
    repo: repo ?? releaseOf(Platform.resolvedExecutable),
    say: say ?? stdout.writeln,
    warn: warn ?? stderr.writeln,
  );
  try {
    return await _Runner(place).run(arguments) ?? 0;
  } on UsageException catch (error) {
    place.warn('$error');
    return 2;
  }
}
