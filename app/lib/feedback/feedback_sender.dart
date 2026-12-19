/// Report a problem (DOCS-contract §6 `feedback/{fid}`): for the developer,
/// never the tutor. The worker drains the node into `feedback.jsonl`.
/// Offline-first: a report is kept on this install until it is written.
/// Attachments go first as base64 chunks to `uploads/{ulid}` (the outbox
/// PUTs oldest first, so they land before the report that names them).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tutor/focus/evidence_upload.dart' show chunkChars;
import 'package:tutor/model/ids.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/util/ulid.dart';

/// One file attached to a report: a pasted picture, a picked file, a photo.
typedef Attachment = ({String name, Uint8List bytes});

/// Largest attachment: 16 chunks of [chunkChars] base64 chars.
const int maxAttachmentBytes = 3000000;

/// Most attachments per report.
const int maxAttachments = 8;

/// Writes reports.
class FeedbackSender {
  /// Creates the sender for device [dev].
  new({
    required this.outbox,
    required this.dev,
    required this.ulid,
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// Where a report waits until the database answers.
  final PutOutbox outbox;

  /// This install's device id.
  final String dev;

  /// fid source.
  final UlidGenerator ulid;
  final int Function() _now;

  /// Saves one report on this install (pushed by [outbox], offline too);
  /// returns its fid. Throws [ArgumentError] for an oversize text, a text
  /// left empty with no attachment, or too many or too big attachments.
  Future<String> send({
    required String text,
    required String route,
    String? session,
    String? msg,
    List<Attachment> files = const [],
  }) async {
    final body = text.trim();
    if (files.length > maxAttachments) {
      throw ArgumentError.value(
        files.length,
        'files',
        'at most $maxAttachments',
      );
    }
    for (final f in files) {
      if (f.bytes.isEmpty || f.bytes.length > maxAttachmentBytes) {
        throw ArgumentError.value(f.name, 'files', 'empty or over 3 MB');
      }
    }
    if ((body.isEmpty && files.isEmpty) || body.length > Feedback.maxText) {
      throw ArgumentError.value(
        body.length,
        'text',
        'must be 1-${Feedback.maxText} characters',
      );
    }
    final refs = [for (final f in files) await _upload(f)];
    final fid = ulid.next();
    final report = Feedback(
      text: body,
      dev: dev,
      at: _now(),
      route: route,
      session: session,
      msg: msg,
      files: refs,
    );
    await outbox.put(Paths.feedback(fid), report.toJson());
    return fid;
  }

  Future<Json> _upload(Attachment f) async {
    final id = ulid.next();
    final text = base64Encode(f.bytes);
    var n = 0;
    for (var i = 0; i < text.length; i += chunkChars) {
      n++;
      final end = i + chunkChars > text.length ? text.length : i + chunkChars;
      await outbox.put(Paths.uploadChunk(id, n), text.substring(i, end));
    }
    return {
      'upload': id,
      'chunks': n,
      'sha256': sha256.convert(f.bytes).toString(),
      'mime': mimeOf(f.name),
      'name': f.name,
    };
  }
}

/// A mime type from [name]'s extension (the worker keeps the bytes as is).
String mimeOf(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'pdf' => 'application/pdf',
    'txt' || 'log' => 'text/plain',
    _ => 'application/octet-stream',
  };
}
