/// What the handlers of the focus projects and of the interviews share.
library;

import 'dart:io';

import 'package:focus_project/focus_project.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

const _maxId = 40;
final _gap = RegExp('[^a-z0-9]+');
final _edge = RegExp(r'^-+|-+$');

/// The day of a request on this PC.
Day todayOf(RequestContext context) => dayOfSeconds(context.parts.now())!;

/// The moment of a request.
DateTime momentOf(RequestContext context) =>
    DateTime.fromMicrosecondsSinceEpoch((context.parts.now() * 1e6).round());

/// The [day] of a checked field.
Day dayAt(Object? day) => Day.tryParse(day! as String)!;

/// A file of the projects that cannot be read: a new request may do better.
RequestError unreadable(Object error) => RequestError(
  .workerError,
  'focus registry unreadable: $error',
  mayRetry: true,
);

/// A refusal of the projects as an answer.
RequestError refusedFocus(String why) => RequestError(.focusRefused, why);

/// [ask], where whatever fails means that the projects cannot be read.
Future<T> readProjects<T>(Future<T> Function() ask) async {
  try {
    return await ask();
  } on FocusProjectException catch (error) {
    throw unreadable(error);
  } on FileSystemException catch (error) {
    throw unreadable(error);
  }
}

/// [change], where a refusal of the projects comes back with their own words.
Future<T> changeProjects<T>(Future<T> Function() change) async {
  try {
    return await change();
  } on UnknownProjectException catch (error) {
    throw refusedFocus('unknown project ${pythonReprOf(error.id)}');
  } on FocusProjectException catch (error) {
    throw refusedFocus(error.message);
  } on FileSystemException catch (error) {
    throw unreadable(error);
  }
}

/// A new id out of [name], in plain ASCII, that is not in [taken].
String projectId(String name, Set<String> taken) {
  final plain = String.fromCharCodes(
    unorm.nfkd(name).runes.where((rune) => rune < 128),
  );
  var base = plain.toLowerCase().replaceAll(_gap, '-').replaceAll(_edge, '');
  if (base.length > _maxId) {
    base = base.substring(0, _maxId).replaceAll(_edge, '');
  }
  if (base.isEmpty) base = 'project';
  var found = base;
  for (var number = 2; taken.contains(found); number++) {
    found = '$base-$number';
  }
  return found;
}
