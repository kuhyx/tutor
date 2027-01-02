import 'dart:io';

import 'package:tutor_server/src/program/tutor_program.dart';

/// The tutor: its server and its commands.
Future<void> main(List<String> arguments) async {
  final code = await runTutor(arguments);
  await stdout.flush();
  await stderr.flush();
  // A program that was started may still hold a pipe open.
  exit(code);
}
