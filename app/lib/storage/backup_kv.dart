/// Backup wrapper around a `KvStore` that mirrors a small set of keys to a
/// JSON file on external storage so they survive uninstall/reinstall on
/// Android.
///
/// The file format:
///   {"version": 1, "keys": {"log.queue": "...", "outbox.puts": "...", ...}}
///
/// Keys are only written/read from the backup if they are in `backedUpKeys`.
/// All IO errors are caught and logged; the app must never break when the
/// permission is missing or the path is unwritable.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:tutor/storage/kv_store.dart';

/// A `KvStore` that delegates to an inner store and also keeps a JSON backup
/// of the keys in `backedUpKeys`.
class BackupKv implements KvStore {
  /// Creates a backup wrapper around `inner` writing to `backupFile`.
  ///
  /// `backupFile` can be a path in a temp directory for tests.
  new(this._inner, this._backupFile);

  final KvStore _inner;
  final File _backupFile;
  bool _keepBackup = false;
  bool _warnedKeep = false;

  /// Keys whose values are mirrored to the backup file.
  static const backedUpKeys = <String>{
    'log.queue',
    'outbox.puts',
    'ui.zoom',
    'home.current_subject',
  };

  /// Opens the backup store, restoring any backed-up keys that the inner
  /// store doesn't already have.
  ///
  /// If the backup file is missing or corrupt, logs and continues with no
  /// restore.
  static Future<BackupKv> open(KvStore inner, File backupFile) async {
    final backup = BackupKv(inner, backupFile);
    await backup._restore();
    return backup;
  }

  /// Restores backed-up keys into the inner store if they are currently absent.
  Future<void> _restore() async {
    if (!_backupFile.existsSync()) {
      debugPrint('tutor backup: no backup file at ${_backupFile.path}');
      return;
    }
    String raw;
    try {
      raw = _backupFile.readAsStringSync();
    } on Exception catch (e) {
      debugPrint('tutor backup: restore failed: $e');
      _keepBackup = true;
      return;
    }
    dynamic parsed;
    try {
      parsed = jsonDecode(raw);
    } on FormatException catch (e) {
      debugPrint('tutor backup: restore failed (format): $e');
      _keepBackup = true;
      return;
    }
    if (parsed is! Map<String, dynamic>) {
      debugPrint('tutor backup: restore failed (root not a map)');
      _keepBackup = true;
      return;
    }
    final version = parsed['version'];
    if (version != 1) {
      debugPrint('tutor backup: unknown version $version, skipping restore');
      _keepBackup = true;
      return;
    }
    final keys = parsed['keys'];
    if (keys is! Map<String, dynamic>) {
      debugPrint('tutor backup: no keys in backup');
      _keepBackup = true;
      return;
    }
    if (keys.isEmpty) {
      debugPrint('tutor backup: no keys in backup');
      _keepBackup = false;
      return;
    }

    for (final entry in keys.entries) {
      final key = entry.key;
      if (!BackupKv.backedUpKeys.contains(key)) continue;

      final existing = await _inner.get(key);
      if (existing == null) {
        final value = entry.value;
        if (value is String) {
          await _inner.set(key, value);
          debugPrint('tutor backup: restored $key');
        } else {
          debugPrint('tutor backup: skipping non-string value for $key');
        }
      }
    }
    // successful restore (even if nothing was actually restored because keys
    // already existed)
    _keepBackup = false;
  }

  /// Rewrites the backup file with current values of all backed-up keys.
  Future<void> _rewriteBackup() async {
    if (_keepBackup) {
      if (!_warnedKeep) {
        _warnedKeep = true;
        debugPrint(
          'tutor backup: existing backup unreadable, not overwriting '
          '${_backupFile.path}',
        );
      }
      return;
    }
    try {
      final keysMap = <String, String>{};
      for (final key in BackupKv.backedUpKeys) {
        final value = await _inner.get(key);
        if (value != null) {
          keysMap[key] = value;
        }
      }

      final data = {'version': 1, 'keys': keysMap};

      // Ensure parent directory exists
      final parent = _backupFile.parent;
      if (!parent.existsSync()) {
        parent.createSync(recursive: true);
      }

      // Write to temp file then rename (atomic)
      final tempFile = File('${_backupFile.path}.tmp');
      await tempFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(data),
      );
      await tempFile.rename(_backupFile.path);
    } on Exception catch (e) {
      debugPrint('tutor backup: write failed: $e');
    }
  }

  @override
  Future<String?> get(String key) => _inner.get(key);

  @override
  Future<void> set(String key, String value) async {
    await _inner.set(key, value);
    if (BackupKv.backedUpKeys.contains(key)) {
      await _rewriteBackup();
    }
  }

  @override
  Future<void> remove(String key) async {
    await _inner.remove(key);
    if (BackupKv.backedUpKeys.contains(key)) {
      await _rewriteBackup();
    }
  }
}
