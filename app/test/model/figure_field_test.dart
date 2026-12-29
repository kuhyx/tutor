import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/figure.dart';
import 'package:tutor/model/message.dart' show Message;

const Map<String, Object> _dot = {
  'kind': 'point',
  'at': [
    [1, 'k'],
  ],
};
const Map<String, Object> _slider = {
  'name': 'k',
  'min': 1,
  'max': 5,
  'value': 9,
};

Map<String, Object?> _fig(List<Object?> items, [Map<String, Object?>? more]) =>
    {
      'x': [0, 10],
      'y': [0, 10],
      'params': [_slider, 3, <String, Object?>{}],
      'items': items,
      ...?more,
    };

void main() {
  test('a figure keeps what can be drawn and drops the rest', () {
    final fig = Fig.parse(
      _fig(
        [
          _dot,
          {'kind': 'plot', 'expr': 'x + k', 'from': 0, 'to': 'k'},
          {'kind': 'path', 'expr': 'cos(t)', 'expr_y': 'k', 'color': 'red'},
          'dot',
          {'kind': 'blob'},
          {'kind': 'plot', 'expr': 'x x'},
          {'kind': 'plot'},
          {'kind': 'circle', 'at': <Object?>[]},
          {
            'kind': 'point',
            'at': [1],
          },
          {
            'kind': 'point',
            'at': [
              ['q', 1],
            ],
          },
          {
            'kind': 'circle',
            'at': [
              [1, 1],
            ],
            'r': 'q',
          },
        ],
        {'equal': true},
      ),
    )!;
    expect(fig.items.map((i) => i.kind), ['point', 'plot', 'path']);
    expect((fig.title, fig.axes, fig.equal), ('', false, true));
    expect(fig.start, {'k': 5.0}); // kept inside the slider
    expect(fig.params.single.label, 'k');
    expect(fig.items[1].curve!(fig.start, 2), (2.0, 7.0));
    expect(fig.items[2].curve!(fig.start, 0), (1.0, 5.0));
    expect(fig.items[2].color, 'red');
  });

  test('a figure that cannot be drawn is left out of the message', () {
    for (final bad in <Object?>[
      null,
      'x',
      _fig([]),
      _fig([_dot], {'x': 3}),
      _fig(
        [_dot],
        {
          'y': [1, 1],
        },
      ),
      _fig([_dot], {'items': 3}),
    ]) {
      final m = Message.fromJson({'role': 'tutor', 'text': 't', 'figure': bad});
      expect(m.figure, isNull, reason: '$bad');
    }
  });
}
