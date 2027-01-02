/// The states of the chats about tasks, one `<id>.json` for each.
///
/// Only the relay writes them. A file that is broken is left out and told, so
/// that one bad file does not stop the page that lists them.
library;

import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// An id of twelve hex signs.
String newStateId([Random? random]) {
  final chance = random ?? Random.secure();
  return [for (var at = 0; at < 12; at++) chance.nextInt(16).toRadixString(16)]
      .join();
}

/// The files of one kind of chat.
class StateFiles {
  /// Those in [folder], each with the last [mostSaid] entries of its thread;
  /// [warn] is told of a broken one.
  const new(this.folder, {required this.warn, this.mostSaid = 40});

  /// Where they are.
  final Directory folder;

  /// Gets a line for the log.
  final void Function(String line) warn;

  /// How much of a thread is kept.
  final int mostSaid;

  File _file(String id) => File('${folder.path}/$id.json');

  /// The state [id]; null when there is none that can be read.
  Json? read(String id) {
    final file = _file(id);
    if (!file.existsSync()) return null;
    try {
      if (pythonJsonDecodeBytes(file.readAsBytesSync()) case final Json state) {
        return state;
      }
      warn('${file.path} is not an object, skipped');
    } on FormatException catch (error) {
      warn('${file.path} unreadable, skipped: ${error.message}');
    } on FileSystemException catch (error) {
      warn('${file.path} unreadable, skipped: ${error.message}');
    }
    return null;
  }

  /// Writes [state] in one step, with the end of its thread, at [ms].
  void write(String id, Json state, int ms) {
    final thread = state['thread']! as List<Object?>;
    state['thread'] = thread.skip(max(0, thread.length - mostSaid)).toList();
    state['updated_ms'] = ms;
    folder.createSync(recursive: true);
    File('${folder.path}/$id.tmp')
      ..writeAsStringSync(pythonJsonEncode(state))
      ..renameSync(_file(id).path);
  }

  /// All that can be read, the oldest first.
  List<(String, Json)> all() {
    if (!folder.existsSync()) return [];
    final ids = [
      for (final entry in folder.listSync())
        if (entry.uri.pathSegments.last case final name
            when name.endsWith('.json') && !name.startsWith('.'))
          name.substring(0, name.length - '.json'.length),
    ]..sort(compareByCodePoint);
    final found = [
      for (final id in ids)
        if (read(id) case final state?) (id, state),
    ];
    num made(int at) => switch (found[at].$2['created_ms']) {
      final num ms => ms,
      _ => 0,
    };
    final order = [for (var at = 0; at < found.length; at++) at]
      ..sort((one, other) {
        final older = made(one).compareTo(made(other));
        return older == 0 ? one.compareTo(other) : older;
      });
    return [for (final at in order) found[at]];
  }
}
