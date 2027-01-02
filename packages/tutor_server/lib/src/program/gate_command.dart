/// `tutor gate`: the lock that stays until the minutes of the day are learned.
library;

import 'dart:io';

import 'package:tutor_server/src/earned_with.dart';
import 'package:tutor_server/src/gate/gate_starter.dart';
import 'package:tutor_server/src/program/tutor_command.dart';

/// Shows the lock if the day asks for it.
class GateCommand extends TutorCommand {
  /// Of `place`. The ledger is always that of the user.
  new(super.place) : super(folder: null) {
    argParser
      ..addFlag(
        'evening',
        negatable: false,
        help: 'the lock of the evening chain, with a way to end the evening',
      )
      ..addFlag(
        'day',
        negatable: false,
        help: 'the lock before cs2: only the credit ends it',
      )
      ..addFlag(
        'production',
        negatable: false,
        help: 'take the keys and the text consoles (else it is a demo)',
      );
  }

  @override
  String get name => 'gate';

  @override
  String get description => 'Lock the screen until the quota of today is paid.';

  @override
  Future<int> act() async {
    final isDay = isSet('day');
    if (isDay == isSet('evening')) usageException('--evening or --day');
    final starter = GateStarter(
      paths: parts.paths,
      earned: earnedWith(parts.projects),
      warn: place.warn,
      show: ({required isDay, required isProduction}) => startGate(
        File('${place.repo.path}/gate/tutor_gate'),
        isDay: isDay,
        isProduction: isProduction,
      ),
    );
    final isProduction = isSet('production');
    return isDay
        ? await starter.day(isProduction: isProduction)
        : await starter.evening(isProduction: isProduction);
  }
}
