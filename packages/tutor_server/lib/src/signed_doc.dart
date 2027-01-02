/// One signed document per file, as the post-mortem keeps its lessons and its
/// reports. leetcode-guard checks the same signature.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/ledger_io.dart';
import 'package:tutor_server/src/store.dart';

/// Reads and writes signed documents.
class SignedDocs {
  /// With the key in [keyFile]; [warn] gets what goes to the log.
  const new({required this.keyFile, required this.warn});

  /// The signing key.
  final File keyFile;

  /// Gets what goes to the log of the service.
  final void Function(String) warn;

  /// What [file] holds; null when it is not there, broken or forged.
  Json? read(File file) {
    if (!file.existsSync()) return null;
    final key = readKey(keyFile, warn: warn);
    if (key == null) return null;
    final Object? found;
    try {
      found = pythonJsonDecodeBytes(file.readAsBytesSync());
    } on FormatException catch (error) {
      warn('post-mortem: ${file.path} unreadable: ${error.message}');
      return null;
    } on FileSystemException catch (error) {
      warn('post-mortem: ${file.path} unreadable: $error');
      return null;
    }
    if (found is Json && rowIsGenuine(found, key)) return found;
    warn('post-mortem: ${file.path} fails its signature, ignored');
    return null;
  }

  /// Signs [doc] and writes it in one step; whether it was written.
  bool write(File file, Json doc) {
    final key = readKey(keyFile, warn: warn);
    if (key == null) {
      warn('post-mortem: no signing key, ${file.path} not written');
      return false;
    }
    final row = {...doc}..remove('hmac');
    row['hmac'] = rowSignature(row, key);
    file.parent.createSync(recursive: true);
    File('${file.path}.tmp')
      ..writeAsStringSync(pythonJsonEncode(row, indent: 1))
      ..renameSync(file.path);
    return true;
  }

  /// Signs [row] and adds it to the rows of [file]; whether it was written.
  bool append(File file, Json row) {
    final key = readKey(keyFile, warn: warn);
    if (key == null) {
      warn('post-mortem: no signing key, ${file.path} not written');
      return false;
    }
    final signed = {...row}..remove('hmac');
    signed['hmac'] = rowSignature(signed, key);
    final lock = File(file.path.replaceFirst(RegExp(r'\.json$'), '.lock'));
    return withFileLock(lock, () {
      final List<Object?> rows;
      try {
        rows = readRows(file);
      } on LedgerError catch (error) {
        warn('post-mortem: $error, row not written');
        return false;
      }
      writeRows(file, [...rows, signed], version: 1);
      return true;
    });
  }
}
