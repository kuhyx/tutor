/// The reports that kuhy writes about the tutor, in `feedback.jsonl`.
///
/// They are apart from the transcripts on purpose: what is there is told to the
/// model again, and a report must never reach it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/python_text.dart';
import 'package:tutor_server/src/store.dart';

/// The names of the categories; a new report has none.
const feedbackCategories = {
  'ui': 'UI',
  'response': "Tutor's response",
  'experience': 'Overall experience',
  'other': 'Other',
};
const _mostText = 4000;

/// What a report says, and the message that it is about.
typedef FeedbackText = ({String? category, String text, int? message});

/// Checks [body], from a lesson with [messages] messages; a [FormatException]
/// says what is wrong. Without a file the text may not be empty.
FeedbackText checkedFeedback(Json body, int messages) {
  final category = body['category'];
  if (category != null && !feedbackCategories.containsKey(category)) {
    throw FormatException('unknown category ${reprOf(category)}');
  }
  final text = body.containsKey('text') ? body['text'] : '';
  final hasFiles = switch (body['files']) {
    final List<Object?> files => files.isNotEmpty,
    _ => false,
  };
  if (text is! String || (pythonStrip(text).isEmpty && !hasFiles)) {
    throw const FormatException('a report needs a text or a file');
  }
  if (lengthOf(text) > _mostText) {
    throw FormatException(
      'text is ${lengthOf(text)} characters; the limit is $_mostText',
    );
  }
  final index = body['message_index'];
  if (index != null && (index is! int || index < 0 || index >= messages)) {
    throw FormatException('message_index ${reprOf(index)} is no message');
  }
  return (
    category: category as String?,
    text: pythonStrip(text),
    message: index as int?,
  );
}

/// The file with the reports.
class FeedbackLog {
  /// In the data folder [root].
  const new(this.root, {required this.now});

  /// The data folder.
  final Directory root;

  /// The time of a new report.
  final DateTime Function() now;

  /// Where the reports are.
  File get file => File('${root.path}/feedback.jsonl');

  // Not the file itself: to resolve one puts a new file in its place.
  File get _lock => File('${root.path}/feedback.lock');

  String get _time =>
      '${now().toUtc().toIso8601String().substring(0, 19)}+00:00';

  static String _line(Json report) =>
      '${pythonJsonEncode(report, ascii: false)}\n';

  /// Every report, oldest first.
  List<Json> read() => [
    if (file.existsSync())
      for (final line in const LineSplitter().convert(file.readAsStringSync()))
        if (pythonStrip(line).isNotEmpty) pythonJsonDecode(line)! as Json,
  ];

  /// Adds [report] with the next number; gives it as it is stored.
  Json record(Json report) => withFileLock(_lock, () {
    final stored = {
      'id': read().fold(0, (most, one) => max(most, one['id']! as int)) + 1,
      'created_at': _time,
      'status': 'open',
      ...report,
    };
    file.writeAsStringSync(_line(stored), mode: FileMode.append, flush: true);
    return stored;
  });

  /// Marks the report [id] as done; false when there is none.
  bool resolve(int id) => withFileLock(_lock, () {
    final reports = read();
    final found = reports.where((one) => one['id'] == id).firstOrNull;
    if (found == null) return false;
    found
      ..['status'] = 'resolved'
      ..['resolved_at'] = _time;
    File('${root.path}/feedback.tmp')
      ..writeAsStringSync(reports.map(_line).join())
      ..renameSync(file.path);
    return true;
  });
}
