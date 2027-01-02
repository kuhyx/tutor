import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tutor_server/src/file_mode.dart';
import 'package:tutor_server/src/parsed_file.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('tutor_parsed'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('a file is parsed again only when its bytes change', () {
    var parsed = 0;
    final files = ParsedFiles((bytes) {
      parsed++;
      return utf8.decode(bytes);
    });
    final file = File('${folder.path}/a')..writeAsStringSync('0123456789');
    final time = file.lastModifiedSync();
    expect([files.read(file), files.read(file)], ['0123456789', '0123456789']);
    expect(parsed, 1);
    // The same length and the same time: in the first bytes, then in the last.
    for (final text in ['x123456789', 'x12345678x']) {
      file
        ..writeAsStringSync(text)
        ..setLastModifiedSync(time);
      expect(files.read(file), text);
    }
    file.writeAsStringSync('');
    expect(files.read(file), '');
    expect(parsed, 4);
  });

  // Less and more than what is compared at once, with and without a rest.
  for (final length in [1, 7, 8, 1 << 18, (1 << 18) + 5, 700003]) {
    test('each change in $length bytes is seen', () {
      var parsed = 0;
      final files = ParsedFiles((bytes) {
        parsed++;
        return bytes;
      });
      final file = File('${folder.path}/a');
      final bytes = Uint8List(length);
      void holds(List<int> now, {required int after}) {
        file.writeAsBytesSync(now);
        expect(files.read(file), now);
        expect(files.read(file), hasLength(now.length));
        expect(parsed, after);
      }

      holds(bytes, after: 1);
      holds(bytes, after: 1);
      bytes[length - 1] = 1;
      holds(bytes, after: 2);
      bytes[length ~/ 2] = 2;
      holds(bytes, after: 3);
      holds([...bytes, 0], after: 4);
      holds(bytes.sublist(1), after: 5);
    });
  }

  test('it forgets the file that was not asked for longest', () {
    final parsed = <String>[];
    final files = ParsedFiles((bytes) => parsed.add(utf8.decode(bytes)));
    File make(int at) => File('${folder.path}/$at')..writeAsStringSync('$at');
    for (var at = 0; at < 65; at++) {
      files
        ..read(make(at))
        ..read(make(0));
    }
    expect(parsed, hasLength(65));
    files.read(make(1));
    expect(parsed.last, '1');
    expect(parsed, hasLength(66));
  });

  test('a private file is for the owner alone', () {
    final file = File('${folder.path}/ż')..writeAsStringSync('key');
    makePrivate(file);
    expect(file.statSync().mode & 0x1ff, 0x180);
    expect(
      () => makePrivate(File('${folder.path}/gone')),
      throwsA(isA<FileSystemException>()),
    );
  });
}
