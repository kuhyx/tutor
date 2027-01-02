/// `phone_sessions.json`: which sessions came from a phone, and which of them
/// still owe credit. Only a help: what counts is in the transcripts, and the
/// server writes a lost entry anew from them.
library;

import 'dart:io';

import 'package:python_compat/python_compat.dart';
import 'package:tutor_server/src/store.dart';

/// The index next to the folder of the sessions.
class PhoneIndex {
  /// For the sessions in [folder]; [warn] gets what went wrong.
  const new(this.folder, {required this.warn});

  /// The folder with the transcripts.
  final Directory folder;

  /// Gets what went wrong.
  final void Function(String) warn;

  String get _path => '${folder.parent.path}/phone_sessions';

  /// The file.
  File get file => File('$_path.json');

  /// Every entry, `{"dev": device, "due": whether it owes credit}`.
  Json read() {
    if (!file.existsSync()) return {};
    try {
      final found = pythonJsonDecodeBytes(file.readAsBytesSync());
      return found is Json ? found : {};
    } on FileSystemException catch (error) {
      warn('${file.path} unreadable, made anew: $error');
    } on FormatException catch (error) {
      warn('${file.path} unreadable, made anew: $error');
    }
    return {};
  }

  /// Sets the entry of [session], in one step.
  void write(String session, String device, {required bool isDue}) {
    final now = read();
    if (now[session] case {'dev': final dev, 'due': final due}
        when dev == device && due == isDue) {
      return;
    }
    now[session] = {'dev': device, 'due': isDue};
    File('$_path.tmp')
      ..writeAsStringSync(pythonJsonEncode(now, indent: 1))
      ..renameSync(file.path);
  }

  /// The newest session of [device]; empty when none is known.
  String newest(String device) => [
    for (final MapEntry(:key, :value) in read().entries)
      if (value case {'dev': final dev} when dev == device) key,
  ].fold('', (last, one) => compareByCodePoint(one, last) > 0 ? one : last);
}
