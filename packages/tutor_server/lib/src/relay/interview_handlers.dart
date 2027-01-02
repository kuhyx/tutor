/// The requests about the duties of an interview project.
///
/// The rules are those of the projects: a trip and the answer for a weekend
/// only get stricter, and evidence is only added. What they refuse comes back
/// with their own words.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:focus_project/focus_project.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart'
    show RtdbError, describeError;
import 'package:tutor_server/src/relay/focus_common.dart';
import 'package:tutor_server/src/relay/interview_rows.dart';
import 'package:tutor_server/src/relay/request_context.dart';
import 'package:tutor_server/src/relay/upload.dart';
import 'package:tutor_server/src/request_error.dart';
import 'package:tutor_server/src/store.dart';

const _pngStart = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const _jpegStart = [0xff, 0xd8, 0xff];

bool _hasAt(Uint8List bytes, int at, List<int> wanted) =>
    bytes.length >= at + wanted.length &&
    wanted.indexed.every((item) => bytes[at + item.$1] == item.$2);

/// The ending of a file of the type [mime], if [bytes] are one.
String? _endingOf(String mime, Uint8List bytes) => switch (mime) {
  'image/png' when _hasAt(bytes, 0, _pngStart) => '.png',
  'image/jpeg' when _hasAt(bytes, 0, _jpegStart) => '.jpg',
  'image/webp'
      when _hasAt(bytes, 0, 'RIFF'.codeUnits) &&
          _hasAt(bytes, 8, 'WEBP'.codeUnits) =>
    '.webp',
  _ => null,
};

Never _refuse(String why) =>
    throw RequestError(.badRequest, 'focus_evidence: $why');

/// Serves `focus_evidence`, `focus_trip` and `focus_weekend`.
class InterviewHandlers {
  /// For the interviews in [projects].
  const new(this.projects);

  /// Where the projects are.
  final FocusProjects projects;

  /// The handlers by kind.
  Map<String, RequestHandler> get byKind => {
    'focus_evidence': _evidence,
    'focus_trip': _trip,
    'focus_weekend': _weekend,
  };

  Future<Json> _evidence(RequestContext context) async {
    final (body, now) = (context.body, momentOf(context));
    final id = body['id']! as String;
    final milestone = body['milestone']! as String;
    final kind = body['kind']! as String;
    if (kind == 'file') {
      final (bytes, ending) = await _upload(context);
      await changeProjects(() async {
        final scratch = Directory('${context.engine.store.root.path}/tmp')
          ..createSync(recursive: true);
        final folder = scratch.createTempSync();
        try {
          final file = File('${folder.path}/screenshot$ending')
            ..writeAsBytesSync(bytes);
          projects.recordEvidence(id, milestone, kind, file: file, now: now);
        } finally {
          folder.deleteSync(recursive: true);
        }
      });
    } else {
      await changeProjects(
        () async => projects.recordEvidence(
          id,
          milestone,
          kind,
          value: body['value'],
          now: now,
        ),
      );
    }
    return await changeProjects(() async => afterChange(projects, id, now));
  }

  /// The image that the request names; it is deleted from the database.
  Future<(Uint8List, String)> _upload(RequestContext context) async {
    final body = context.body;
    final missing = [
      for (final name in ['upload', 'chunks', 'sha256', 'mime'])
        if (body[name] == null) name,
    ];
    if (missing.isNotEmpty) _refuse('a file needs ${missing.join(', ')}');
    final tree = context.parts.tree;
    final path = 'uploads/${body['upload']}';
    final Object? node;
    try {
      node = await tree.get(path);
    } on RtdbError catch (error) {
      throw RequestError(
        .workerError,
        'the upload could not be read: ${describeError(error)}',
        mayRetry: true,
      );
    }
    try {
      final bytes = uploadedBytes(
        node,
        parts: body['chunks']! as int,
        hash: body['sha256'],
      );
      final mime = body['mime']! as String;
      final ending = _endingOf(mime, bytes);
      if (ending == null) _refuse('the upload is not a $mime file');
      return (bytes, ending);
    } on FormatException catch (error) {
      _refuse(error.message);
    } finally {
      try {
        await tree.delete(path);
      } on RtdbError catch (error) {
        context.parts.log(
          'WARNING',
          'the upload $path was not deleted: ${describeError(error)}',
        );
      }
    }
  }

  Future<Json> _trip(RequestContext context) => changeProjects(() async {
    final (body, now) = (context.body, momentOf(context));
    final id = body['id']! as String;
    final trip = Trip(dayAt(body['start']), dayAt(body['end']));
    final project = await projects.addTrip(id, trip.start, trip.end, now: now);
    final test = project.testAt!.day;
    for (final saturday in saturdaysBefore(test, project.start)) {
      if (!trip.covers(saturday)) continue;
      if (project.weekendAnswers[saturday] ?? false) continue;
      await projects.answerWeekend(id, saturday, trip: true, now: now);
    }
    return afterChange(projects, id, now);
  });

  Future<Json> _weekend(RequestContext context) => changeProjects(() async {
    final (body, now) = (context.body, momentOf(context));
    final id = body['id']! as String;
    await projects.answerWeekend(
      id,
      dayAt(body['saturday']),
      trip: body['trip']! as bool,
      now: now,
    );
    return afterChange(projects, id, now);
  });
}
