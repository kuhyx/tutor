import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/focus/evidence_upload.dart' show chunkChars;
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/util/ulid.dart';

import '../support/fake_rtdb.dart';

void main() {
  test('writes one report under feedback/{fid}, no category', () async {
    final db = FakeRtdb();
    final box = PutOutbox(db.client(), MemoryKv());
    final sender = FeedbackSender(
      outbox: box,
      dev: '0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10',
      ulid: UlidGenerator(),
      now: () => 42,
    );
    final fid = await sender.send(
      text: '  same image twice ',
      route: '/session',
      session: '20261012-170448-5b71',
      msg: 'm0007',
    );
    await box.flush();
    final node = getAt(db.root, 'tutor/v1-e2e/feedback/$fid')! as Map;
    expect(node['text'], 'same image twice');
    expect(node.containsKey('category'), isFalse);
    expect(node.containsKey('files'), isFalse);
    expect(node['at'], 42);
    expect(node['msg'], 'm0007');
    expect(() => sender.send(text: ' ', route: '/'), throwsArgumentError);
    final real = FeedbackSender(outbox: box, dev: 'd', ulid: UlidGenerator());
    final id = await real.send(text: 'x', route: '/');
    await box.flush();
    expect(
      (getAt(db.root, 'tutor/v1-e2e/feedback/$id')! as Map)['at'],
      isPositive,
    );
  });

  test('attachments: chunks to uploads/, listed on the report', () async {
    final db = FakeRtdb();
    final box = PutOutbox(db.client(), MemoryKv());
    final sender = FeedbackSender(outbox: box, dev: 'd', ulid: UlidGenerator());
    // Two chunks: 4 base64 chars per 3 bytes, a few bytes over one chunk.
    final big = Uint8List(chunkChars ~/ 4 * 3 + 9)..fillRange(0, 9, 7);
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2]);
    // Text may be empty when a file is attached.
    final fid = await sender.send(
      text: ' ',
      route: '/',
      files: [(name: 'shot.png', bytes: png), (name: 'log.pdf', bytes: big)],
    );
    await box.flush();
    final node = getAt(db.root, 'tutor/v1-e2e/feedback/$fid')! as Map;
    expect(node['text'], '');
    final files = (node['files'] as List).cast<Map<String, dynamic>>();
    expect(files.map((f) => f['mime']), ['image/png', 'application/pdf']);
    expect(files.map((f) => f['chunks']), [1, 2]);
    for (final (f, bytes) in [(files[0], png), (files[1], big)]) {
      final up = getAt(db.root, 'tutor/v1-e2e/uploads/${f['upload']}')! as Map;
      final joined = [
        for (var n = 1; n <= (f['chunks'] as int); n++)
          up['c${n.toString().padLeft(4, '0')}'] as String,
      ].join();
      expect(base64Decode(joined), bytes);
      expect(f['sha256'], sha256.convert(bytes).toString());
    }
    expect(() => sender.send(text: '', route: '/'), throwsArgumentError);
    expect(
      () => sender.send(
        text: 'x',
        route: '/',
        files: [
          for (var i = 0; i <= maxAttachments; i++) (name: 'a', bytes: png),
        ],
      ),
      throwsArgumentError,
    );
    expect(
      () => sender.send(
        text: 'x',
        route: '/',
        files: [(name: 'a', bytes: Uint8List(0))],
      ),
      throwsArgumentError,
    );
    expect(
      () => sender.send(
        text: 'x',
        route: '/',
        files: [(name: 'a', bytes: Uint8List(maxAttachmentBytes + 1))],
      ),
      throwsArgumentError,
    );
  });

  test('mimeOf reads the extension', () {
    expect(
      [
        for (final n in [
          'a.PNG',
          'b.jpg',
          'c.jpeg',
          'd.webp',
          'e.gif',
          'f.pdf',
          'g.txt',
          'h.log',
          'i.zip',
          'noext',
        ])
          mimeOf(n),
      ],
      [
        'image/png',
        'image/jpeg',
        'image/jpeg',
        'image/webp',
        'image/gif',
        'application/pdf',
        'text/plain',
        'text/plain',
        'application/octet-stream',
        'application/octet-stream',
      ],
    );
  });
}
