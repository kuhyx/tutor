/// What all commands of the tutor share.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:tutor_server/src/program/parts.dart';
import 'package:tutor_server/src/request_error.dart';

/// Where a command runs and what it prints to.
class CommandPlace {
  /// In [environment], of the release [repo].
  const new({
    required this.environment,
    required this.repo,
    required this.say,
    required this.warn,
  });

  /// The environment of this process.
  final Map<String, String> environment;

  /// The release.
  final Directory repo;

  /// Prints a line of the answer.
  final void Function(String line) say;

  /// Prints a line beside the answer.
  final void Function(String line) warn;
}

/// One command: its arguments, its answer, its exit code.
abstract class TutorCommand extends Command<int> {
  /// Of [place]; [folder] is the variable that `--data` sets, if it has one.
  new(this.place, {String? folder = 'TUTOR_DATA'}) : _folder = folder {
    if (folder != null) {
      argParser.addOption(
        'data',
        help: 'another data folder',
        valueHelp: 'DIR',
      );
    }
  }

  /// Where it runs.
  final CommandPlace place;
  final String? _folder;

  /// How many words it takes, at least and at most.
  (int, int) get words => (0, 0);

  /// The words after the name.
  List<String> get rest => argResults!.rest;

  /// The value of the option [name].
  String? textOf(String name) => argResults!.option(name);

  /// Whether the flag [name] is set.
  bool isSet(String name) => argResults!.flag(name);

  /// The number that the option [name] says.
  int numberOf(String name) =>
      int.tryParse(textOf(name)!) ?? usageException('--$name is a number');

  /// What is on this PC, or in the folder that `--data` names.
  late final parts = TutorParts(
    environment: {...place.environment, ?_folder: ?textOf('data')},
    repo: place.repo,
    warn: place.warn,
  );

  /// Prints [line].
  void say(String line) => place.say(line);

  /// Does the work; gives the exit code.
  Future<int> act();

  @override
  Future<int> run() async {
    final (least, most) = words;
    if (rest.length < least || rest.length > most) {
      usageException('$name takes $least to $most words, not ${rest.length}');
    }
    try {
      return await act();
    } on RequestError catch (error) {
      say('refused: ${error.message}');
      return 2;
    } finally {
      await parts.close();
    }
  }
}
