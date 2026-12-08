/// The io half of `kv_open.dart`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tutor/storage/backup_kv.dart';
import 'package:tutor/storage/kv_store.dart';

/// The production application id; its backup dir is plain `Tutor`.
const prodPackageName = 'com.kuhy.tutor';

/// The backup file for the app running as [packageName].
///
/// The prod app keeps `/sdcard/Tutor/backup.json`; any other id (a
/// `--slot` test build, `com.kuhy.slotN`) gets `/sdcard/Tutor-<last part>/`,
/// so a test build never reads or overwrites kuhy's backup.
File backupFileFor(String packageName) {
  final name = packageName == prodPackageName
      ? 'Tutor'
      : 'Tutor-${packageName.split('.').last}';
  return File('/sdcard/$name/backup.json');
}

/// The package name of this process: on Android the process name, which
/// `/proc/self/cmdline` holds up to the first NUL, is the application id.
String _packageName() {
  // coverage:ignore-start
  final raw = File('/proc/self/cmdline').readAsBytesSync();
  final end = raw.indexOf(0);
  return utf8.decode(end < 0 ? raw : raw.sublist(0, end)).split(':').first;
  // coverage:ignore-end
}

/// Opens shared_preferences, wrapped on Android in a [BackupKv] that mirrors
/// the locally-held state that is not re-fetched from the PC (`log.queue`,
/// `outbox.puts`, `ui.zoom`, `home.current_subject`) to `backup.json` (see
/// [backupFileFor]) so it survives an uninstall + reinstall (the
/// `MANAGE_EXTERNAL_STORAGE` permission keeps the dir across reinstalls; see
/// `android/app/src/main/AndroidManifest.xml`).
Future<KvStore> openKv() async {
  final inner = await PrefsKv.open();
  if (Platform.isAndroid) {
    // Android only; the VM tests run on Linux. BackupKv is tested directly.
    // coverage:ignore-line
    return await BackupKv.open(inner, backupFileFor(_packageName()));
  }
  return inner;
}
