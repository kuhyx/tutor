import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/storage/kv_open_io.dart';

void main() {
  test('prod app backs up to /sdcard/Tutor', () {
    expect(backupFileFor('com.kuhy.tutor').path, '/sdcard/Tutor/backup.json');
  });

  test('a slot build gets its own dir, never the prod one', () {
    expect(
      backupFileFor('com.kuhy.slot1').path,
      '/sdcard/Tutor-slot1/backup.json',
    );
  });
}
