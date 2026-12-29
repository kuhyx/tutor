import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/card_visual.dart';
import 'package:tutor/model/request_body.dart';

import '../support/card_drawings.dart';

void main() {
  test('a card reads and writes its drawing, and lives without one', () {
    final front = drawnCard({'side': 'front', 'figure': square});
    expect(front.visual!.onFront, isTrue);
    expect(front.visual!.figure!.title, 'a square');
    expect(front.toJson()['visual'], {'side': 'front', 'figure': square});
    final coded = {
      'side': 'back',
      'shader': {'title': 'red', 'source': 'void main() {}'},
    };
    expect(drawnCard(coded).toJson()['visual'], coded);
    expect(drawnCard(null).toJson().containsKey('visual'), isFalse);
    for (final bad in <Object?>[
      'a square',
      <String, Object?>{'side': 'back'},
      {
        'side': 'back',
        'figure': {...square, 'items': <Object?>[]},
      },
    ]) {
      expect(CardVisual.parse(bad), isNull, reason: '$bad');
    }
  });

  test('an edit keeps the drawing unless it is taken off', () {
    RequestBody edit({bool clear = false}) => RequestBody.cardEdit(
      subject: 's',
      module: 'm',
      front: 'f',
      back: 'b',
      source: 'https://x.org',
      excerpt: 'e',
      clearVisual: clear,
    );
    expect(edit().body.containsKey('visual'), isFalse);
    expect(edit(clear: true).body, containsPair('visual', ''));
  });
}
