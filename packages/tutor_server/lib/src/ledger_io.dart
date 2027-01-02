/// The files of the signed credit ledger.
library;

import 'dart:io';

import 'package:python_compat/lock.dart';
import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/store.dart';

/// Where the ledger is, and the key that signs it.
class LedgerPaths {
  /// The files in [folder], signed with [keyFile].
  const new({required this.folder, required this.keyFile});

  /// Those in use; `TUTOR_DATA` and `TUTOR_KEY` move them for a test.
  factory ofUser([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final key = env['TUTOR_KEY'] ?? '';
    return LedgerPaths(
      folder: dataDir(env),
      keyFile: File(key.isEmpty ? '/etc/workout-locker/hmac.key' : key),
    );
  }

  /// The data folder.
  final Directory folder;

  /// The signing key.
  final File keyFile;

  /// The credit rows, which earned_time reads.
  File get ledger => File('${folder.path}/ledger.json');

  /// What a writer holds, as two tabs may earn credit at once.
  File get lock => File('${folder.path}/ledger.lock');
}

/// The ledger is there but cannot be read. It is never emptied for that.
class LedgerError implements Exception {
  /// With what is wrong.
  const new(this.message);

  /// What is wrong.
  final String message;

  @override
  String toString() => message;
}

/// The signing key; null when it is empty or cannot be read, which [warn] gets.
List<int>? readKey(File file, {required void Function(String) warn}) {
  try {
    final bytes = file.readAsBytesSync();
    bool isBlank(int byte) => byte == 32 || (byte >= 9 && byte <= 13);
    var (from, to) = (0, bytes.length);
    while (from < to && isBlank(bytes[from])) {
      from++;
    }
    while (to > from && isBlank(bytes[to - 1])) {
      to--;
    }
    return from == to ? null : bytes.sublist(from, to);
  } on FileSystemException catch (error) {
    warn('signing key ${file.path} unreadable: $error');
    return null;
  }
}

/// The `entries` of [ledger]; a missing file has none.
List<Object?> readRows(File ledger) {
  // A folder in its place is an error, not an empty ledger.
  if (FileSystemEntity.typeSync(ledger.path) == .notFound) return [];
  final Object? read;
  try {
    read = pythonJsonDecodeBytes(ledger.readAsBytesSync());
  } on FileSystemException catch (error) {
    throw LedgerError('${ledger.path} is unreadable: $error');
  } on FormatException catch (error) {
    throw LedgerError('${ledger.path} is unreadable: ${error.message}');
  }
  return switch (read) {
    {'entries': final List<Object?> rows} => rows,
    _ => throw LedgerError('${ledger.path} has no entries array'),
  };
}

/// Replaces [ledger] in one step: a reader sees the old file or the new one.
void writeRows(File ledger, List<Object?> rows, {int? version}) =>
    writePrivate(ledger, {'version': ?version, 'entries': rows});

/// Replaces [file] with [data] in one step, readable by him alone.
void writePrivate(File file, Object? data) {
  file.parent.createSync(recursive: true);
  final made = File('${file.path}.$pid.tmp')..createSync();
  // Only he may read it, as with Python's temporary file.
  makePrivate(made);
  made
    ..writeAsStringSync(pythonJsonEncode(data, indent: 1), flush: true)
    ..renameSync(file.path);
}

/// Runs [body] while this process alone may write the ledger.
Future<T> withLedger<T>(File lock, Future<T> Function() body) async {
  lock.parent.createSync(recursive: true);
  final held = await FileLock.of(lock.path);
  try {
    return await body();
  } finally {
    held.release();
  }
}

/// As [withLedger] for a [body] that waits for nothing. It stops the whole
/// program while it waits, so a file has either this or [withLedger].
T withFileLock<T>(File lock, T Function() body) {
  lock.parent.createSync(recursive: true);
  var held = FileLock.tryOf(lock.path);
  while (held == null) {
    sleep(const Duration(milliseconds: 10));
    held = FileLock.tryOf(lock.path);
  }
  try {
    return body();
  } finally {
    held.release();
  }
}
