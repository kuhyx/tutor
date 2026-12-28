import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/message.dart';

void main() {
  test('a shader without a title is shown, a bad one is left out', () {
    Shd? of(Object? raw) =>
        Message.fromJson({'role': 'tutor', 'text': 't', 'shader': raw}).shader;
    expect(of({'source': 'void main() {}'})?.title, '');
    for (final bad in <Object?>[
      null,
      'void main() {}',
      {'title': 'x'},
      {'title': 'x', 'source': ' \n'},
      {'title': 'x', 'source': '/' * (Shd.maxSource + 1)},
    ]) {
      expect(of(bad), isNull, reason: '$bad');
    }
  });
}
