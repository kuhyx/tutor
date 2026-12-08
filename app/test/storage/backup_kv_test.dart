import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/storage/backup_kv.dart';
import 'package:tutor/storage/kv_store.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('backup_kv_test');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  File backupPath() => File('${tmp.path}/backup.json');

  test('set of a backed-up key writes the file', () async {
    final kv = BackupKv(MemoryKv(), backupPath());
    await kv.set('ui.zoom', '1.1');
    final raw = await backupPath().readAsString();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    expect(data['version'], 1);
    expect((data['keys'] as Map<String, dynamic>)['ui.zoom'], '1.1');
  });

  test('set of another key does not add it to the file', () async {
    final inner = MemoryKv();
    final kv = BackupKv(inner, backupPath());
    await kv.set('device_id', 'abc');
    await kv.set('log.queue', '["e1"]');
    final data =
        jsonDecode(await backupPath().readAsString()) as Map<String, dynamic>;
    final keys = data['keys'] as Map<String, dynamic>;
    expect(keys.containsKey('device_id'), isFalse);
    expect(keys['log.queue'], '["e1"]');
    // the inner store still sees the plain key
    expect(await inner.get('device_id'), 'abc');
  });

  test('remove updates the file', () async {
    final kv = BackupKv(MemoryKv(), backupPath());
    await kv.set('outbox.puts', '{}');
    await kv.remove('outbox.puts');
    final data =
        jsonDecode(await backupPath().readAsString()) as Map<String, dynamic>;
    expect(
      (data['keys'] as Map<String, dynamic>).containsKey('outbox.puts'),
      isFalse,
    );
  });

  test('open() restores into an empty store', () async {
    // seed a backup
    final seeder = BackupKv(MemoryKv(), backupPath());
    await seeder.set('home.current_subject', 's1');
    await seeder.set('ui.zoom', '1.2');

    // fresh install: empty inner store
    final inner = MemoryKv();
    expect(await inner.get('home.current_subject'), isNull);
    final kv = await BackupKv.open(inner, File(backupPath().path));
    expect(await kv.get('home.current_subject'), 's1');
    expect(await kv.get('ui.zoom'), '1.2');
  });

  test('open() does not overwrite an existing value', () async {
    // seed a backup with an old value
    await BackupKv(MemoryKv(), backupPath()).set('ui.zoom', '0.8');

    // live install: inner store already has a newer value
    final inner = MemoryKv();
    await inner.set('ui.zoom', '1.5');
    await BackupKv.open(inner, File(backupPath().path));
    expect(await inner.get('ui.zoom'), '1.5');
  });

  test('corrupt file: no throw, no restore', () async {
    final file = backupPath()..writeAsStringSync('{not json');
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('unknown version: no throw, no restore', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({'version': 99, 'keys': <String, String>{}}),
      );
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('missing file: no throw, no restore', () async {
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, File('${tmp.path}/nope.json'));
    expect(await kv.get('ui.zoom'), isNull);
    // sets still work after a missing backup
    await kv.set('ui.zoom', '1.0');
    expect(await kv.get('ui.zoom'), '1.0');
  });

  test('write failure (backup path inside a regular file): no throw', () async {
    // a regular file where the directory should be
    File('${tmp.path}/block').writeAsStringSync('x');
    final file = File('${tmp.path}/block/backup.json');
    final kv = BackupKv(MemoryKv(), file);
    await kv.set('ui.zoom', '1.0'); // rewrite fails: parent is a file
    expect(await kv.get('ui.zoom'), '1.0'); // inner still worked
  });

  test('remove on write-failure path: no throw', () async {
    File('${tmp.path}/block2').writeAsStringSync('x');
    final file = File('${tmp.path}/block2/backup.json');
    final inner = MemoryKv();
    await inner.set('ui.zoom', '1.0');
    final kv = BackupKv(inner, file);
    await kv.remove('ui.zoom');
    expect(await inner.get('ui.zoom'), isNull);
  });

  test('restore skips keys outside backedUpKeys', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'keys': {'ui.zoom': '1.1', 'device_id': 'secret'},
        }),
      );
    final inner = MemoryKv();
    await BackupKv.open(inner, file);
    expect(await inner.get('ui.zoom'), '1.1');
    expect(await inner.get('device_id'), isNull);
  });

  // --- New tests for wrong-shape backup handling ---

  test('wrong shape: array root', () async {
    final file = backupPath()..writeAsStringSync(jsonEncode(<dynamic>[]));
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('wrong shape: string root', () async {
    final file = backupPath()..writeAsStringSync(jsonEncode('x'));
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('wrong shape: version as string', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({'version': '1', 'keys': <String, String>{}}),
      );
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('wrong shape: keys as array', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'keys': <Object>['ui.zoom'],
        }),
      );
    final before = file.readAsBytesSync();
    final kv = await BackupKv.open(MemoryKv(), file);
    expect(await kv.get('ui.zoom'), isNull);
    await kv.set('ui.zoom', '1.0');
    expect(file.readAsBytesSync(), before, reason: 'not overwritten');
  });

  test('unreadable existing file: no throw, not overwritten', () async {
    final file = backupPath()..writeAsStringSync('{"version":1}');
    Process.runSync('chmod', ['000', file.path]);
    addTearDown(() => Process.runSync('chmod', ['600', file.path]));
    final kv = await BackupKv.open(MemoryKv(), file);
    expect(await kv.get('ui.zoom'), isNull);
    await kv.set('ui.zoom', '1.0');
    Process.runSync('chmod', ['600', file.path]);
    expect(file.readAsStringSync(), '{"version":1}');
  });

  test('wrong shape: non-string value in keys', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'keys': {'ui.zoom': 5},
        }),
      );
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  test('restore skips non-string key value, restores other', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'keys': {'ui.zoom': 5, 'home.current_subject': 's1'},
        }),
      );
    final inner = MemoryKv();
    await BackupKv.open(inner, file);
    expect(await inner.get('ui.zoom'), isNull);
    expect(await inner.get('home.current_subject'), 's1');
  });

  test('empty keys object: nothing restored, no throw', () async {
    final file = backupPath()
      ..writeAsStringSync(
        jsonEncode({'version': 1, 'keys': <String, String>{}}),
      );
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    expect(await kv.get('ui.zoom'), isNull);
  });

  // --- Tests for _keepBackup behavior ---

  test('corrupt existing file then set: file unchanged', () async {
    // Create a valid backup first
    final file = backupPath();
    await BackupKv(MemoryKv(), file).set('ui.zoom', '2.0');
    // Corrupt it
    file.writeAsStringSync('{corrupt');
    final originalBytes = file.readAsBytesSync();

    // Open with corrupt file, then set a new value
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    await kv.set('ui.zoom', '1.0');

    // File should be byte-for-byte unchanged
    final afterBytes = file.readAsBytesSync();
    expect(afterBytes, originalBytes);
  });

  test('missing file then set: file created', () async {
    final file = File('${tmp.path}/newbackup.json');
    expect(file.existsSync(), isFalse);
    final inner = MemoryKv();
    final kv = await BackupKv.open(inner, file);
    await kv.set('ui.zoom', '1.0');
    expect(file.existsSync(), isTrue);
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(data['version'], 1);
    expect((data['keys'] as Map<String, dynamic>)['ui.zoom'], '1.0');
  });

  test(
    'open with all keys already in inner then set: file rewritten',
    () async {
      // Seed a backup
      final file = backupPath();
      await BackupKv(MemoryKv(), file).set('ui.zoom', '1.0');
      final originalBytes = file.readAsBytesSync();

      // Inner already has all backed-up keys
      final inner = MemoryKv();
      await inner.set('ui.zoom', '1.5');
      await inner.set('home.current_subject', 's1');
      await inner.set('log.queue', '[]');
      await inner.set('outbox.puts', '{}');

      // Open - should restore nothing (all exist)
      await BackupKv.open(inner, file);

      // Now set a key - should rewrite the file
      await inner.set('ui.zoom', '2.0');
      // The BackupKv will rewrite on set
      final kv = BackupKv(inner, file);
      await kv.set('ui.zoom', '2.0');

      // File should have been rewritten (different content)
      final afterBytes = file.readAsBytesSync();
      expect(afterBytes, isNot(equals(originalBytes)));
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect((data['keys'] as Map<String, dynamic>)['ui.zoom'], '2.0');
    },
  );
}
