import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/ui/session/figure_painter.dart';
import 'package:tutor/ui/session/figure_view.dart';
import 'package:tutor/ui/session/message_tile.dart';

import '../support/no_words.dart';
import '../support/ui.dart';

const Map<String, Object?> _bend = {
  'title': 'pow bends the line',
  'x': [0, 1],
  'y': [0, 1],
  'axes': true,
  'params': [
    {'name': 'k', 'label': 'exponent', 'min': 0, 'max': 8, 'value': 2},
  ],
  'items': [
    {'kind': 'plot', 'from': 0, 'to': 1, 'expr': 'pow(x,k)', 'label': 'curve'},
  ],
};

Map<String, Object?> _with(List<Map<String, Object?>> items) => {
  'title': 'all',
  'x': [-2, 2],
  'y': [-2, 2],
  'equal': true,
  'axes': true,
  'params': [
    {'name': 'a', 'label': 'a', 'min': -1, 'max': 1, 'value': 1},
  ],
  'items': items,
};

void main() {
  Future<void> show(WidgetTester t, Map<String, Object?> figure) =>
      pumpScreen(t, Scaffold(body: FigureView(Fig.parse(figure)!)));

  // The drawing's pixels as one number: another number, another drawing.
  Future<int> look(WidgetTester t) async {
    final box = t.renderObject<RenderRepaintBoundary>(
      find
          .descendant(
            of: find.byType(FigureView),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    var pixels = 0;
    await t.runAsync(() async {
      final image = await box.toImage();
      final data = await image.toByteData();
      image.dispose();
      pixels = Object.hashAll(data!.buffer.asUint32List());
    });
    return pixels;
  }

  testWidgets('dragging a slider changes the value and the drawing', (t) async {
    await show(t, _bend);
    expect(find.bySemanticsLabel('pow bends the line'), findsWidgets);
    expect(find.text('exponent = 2.00', findRichText: true), findsOneWidget);
    Map<String, double> env() => t
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<FigurePainter>()
        .single
        .env;
    expect(env(), {'k': 2.0});
    await t.tap(find.byType(Slider)); // its middle
    await t.pump();
    expect(env()['k'], closeTo(4, 0.2));
    expect(find.text('exponent = 2.00', findRichText: true), findsNothing);
  });

  const at = [
    [-1, -1],
    [1, -1],
    ['a', 1],
  ];
  for (final item in <Map<String, Object?>>[
    {'kind': 'plot', 'from': -2, 'to': 2, 'expr': 'x', 'fill': true},
    {'kind': 'plot', 'from': -2, 'to': 2, 'expr': '1/x'},
    {'kind': 'path', 'expr': 'cos(6*t)', 'expr_y': 'sin(6*t)'},
    {'kind': 'point', 'at': at},
    {'kind': 'line', 'at': at, 'dashed': true},
    {'kind': 'arrow', 'at': at.sublist(1)},
    {'kind': 'polygon', 'at': at, 'fill': true},
    {
      'kind': 'circle',
      'at': [at.first],
      'r': 'a',
      'fill': true,
    },
    {'kind': 'angle', 'at': at},
    {
      'kind': 'angle',
      'at': [at[2], at[1], at[0]],
    },
    {
      'kind': 'text',
      'at': [at.first],
    },
    {
      'kind': 'bar',
      'at': [
        [-1, 1],
        [1, -1],
      ],
    },
  ]) {
    testWidgets('draws ${item['kind']} ${item['expr'] ?? ''}', (t) async {
      const far = {
        'kind': 'point',
        'at': [
          [90, 90],
        ],
      };
      await show(t, _with([far]));
      final empty = await look(t);
      await show(t, _with([far, item]));
      final bare = await look(t);
      // A text is nothing without its label.
      expect(bare == empty, item['kind'] == 'text');
      await show(
        t,
        _with([
          far,
          {...item, 'label': 'here', 'color': 'red'},
        ]),
      );
      expect(await look(t), isNot(bare));
    });
  }

  testWidgets('a text inside a filled shape has no plate behind it', (t) async {
    const text = {
      'kind': 'text',
      'at': [
        [0, 0],
      ],
      'label': 'box',
    };
    const box = {
      'kind': 'polygon',
      'at': [
        [-1, -1],
        [1, -1],
        [1, 1],
        [-1, 1],
      ],
    };
    const disc = {
      'kind': 'circle',
      'at': [
        [0, 0],
      ],
      'r': 1,
    };
    final drawing = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is FigurePainter,
    );
    for (final shape in [box, disc]) {
      await show(t, _with([shape, text]));
      expect(drawing, paints..rrect());
      await show(
        t,
        _with([
          {...shape, 'fill': true},
          text,
        ]),
      );
      expect(drawing, isNot(paints..rrect()));
    }
  });

  testWidgets('what has no value at a slider value is left out', (t) async {
    await show(
      t,
      _with([
        {
          'kind': 'point',
          'at': [
            ['sqrt(0-a)', 0],
          ],
          'label': 'gone',
        },
        {'kind': 'plot', 'from': -2, 'to': 2, 'expr': 'log(0-a)'},
        {
          'kind': 'arrow',
          'at': [
            [1, 1],
            ['a', 1],
          ],
        },
        {
          'kind': 'angle',
          'at': [
            [1, 1],
            ['a', 1],
            [0, 0],
          ],
        },
        {
          'kind': 'circle',
          'at': [
            [0, 0],
          ],
          'r': 'sqrt(0-a)',
        },
      ]),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('a font that arrives late repaints the drawing', (t) async {
    // The web app fetches the font of a label's "∫" after the first paint.
    await show(t, _bend);
    final paint = t.renderObject(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is FigurePainter,
      ),
    );
    expect(paint.debugNeedsPaint, isFalse);
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/system',
      const JSONMessageCodec().encodeMessage(const {'type': 'fontsChange'}),
      (_) {},
    );
    expect(paint.debugNeedsPaint, isTrue);
    await t.pump();
  });

  testWidgets('a message shows its figure, capped, with no words of the app', (
    t,
  ) async {
    await pumpScreen(
      t,
      Scaffold(
        body: SingleChildScrollView(
          child: MessageTile(
            message: Message.fromJson(const {
              'role': 'tutor',
              'text': '',
              'figure': _bend,
            }),
            mediaHeight: 120,
          ),
        ),
      ),
    );
    final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is FigurePainter,
    );
    expect(t.getSize(paint).height, 120);
    await expectNoWords(t, 'figure');
  });
}
