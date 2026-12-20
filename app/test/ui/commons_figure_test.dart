// A Commons picture sits on a light backing: line drawings with a
// transparent background (dark ink, made for a white page) must not vanish
// into the dark theme. A crop the tutor chose shows only that part, marked.
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/media.dart';
import 'package:tutor/ui/session/media.dart';

import '../support/ui.dart';

const _img = Img(
  url: 'https://upload.wikimedia.org/wikipedia/commons/x/xx/Mlp.svg.png',
  title: 'Multilayer Perceptron',
  author: 'Louis PL',
  licence: 'CC BY-SA 4.0',
  pageUrl: 'https://commons.wikimedia.org/wiki/File:Mlp.svg',
);

void main() {
  testWidgets('a transparent picture is drawn on a light backing', (t) async {
    await pumpScreen(
      t,
      const Scaffold(body: Column(children: [CommonsFigure(_img)])),
    );
    final backing = find.byKey(CommonsFigure.backingKey);
    expect(backing, findsOneWidget);
    final box = t.widget<ColoredBox>(backing);
    expect(box.color, AppPalette.paperRaised);
    expect(box.color.computeLuminance(), greaterThan(0.9), reason: 'light');
    expect(
      find.descendant(of: backing, matching: find.byType(Image)),
      findsOneWidget,
      reason: 'the picture is painted over the backing',
    );
  });

  group('crop', () {
    test('parses a sound box, refuses anything else', () {
      final c = ImgCrop.parse([0.5, 0.25, 1, 0.75]);
      expect(c?.toJson(), [0.5, 0.25, 1.0, 0.75]);
      expect(c?.width, 0.5);
      expect(c?.height, 0.5);
      for (final bad in <Object?>[
        null,
        'x',
        [0.5, 0.5, 1],
        [0.5, '0.5', 1, 1],
        [0.6, 0, 0.5, 1],
        [0, 0.6, 1, 0.5],
        [-0.1, 0, 1, 1],
        [0, 0, 1, 1.5],
      ]) {
        expect(ImgCrop.parse(bad), isNull, reason: '$bad');
      }
    });

    test('travels in the IMG record and back', () {
      final img = Img.fromJson({
        ..._img.toJson(),
        'crop': [0.5, 0.5, 1, 1],
      });
      expect(img.crop?.toJson(), [0.5, 0.5, 1.0, 1.0]);
      expect(img.toJson()['crop'], [0.5, 0.5, 1.0, 1.0]);
      expect(Img.fromJson(_img.toJson()).crop, isNull);
      expect(_img.toJson().containsKey('crop'), isFalse);
      final bad = Img.fromJson({..._img.toJson(), 'crop': 'nope'});
      expect(bad.crop, isNull, reason: 'a bad crop shows the whole picture');
    });

    testWidgets('shows only the chosen part, at the picture own scale', (
      t,
    ) async {
      const whole = Key('whole');
      await pumpScreen(
        t,
        const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: CroppedPicture(
              ImgCrop(0.5, 0.25, 1, 0.75),
              SizedBox(key: whole, width: 800, height: 600),
            ),
          ),
        ),
      );
      final box = t.getRect(find.byType(CroppedPicture));
      expect(box.size, const Size(400, 300));
      final child = t.getRect(find.byKey(whole));
      expect(child.topLeft - box.topLeft, const Offset(-400, -150));
    });

    testWidgets('a crop too big for the room is scaled down whole', (t) async {
      const whole = Key('whole');
      await pumpScreen(
        t,
        const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: 150,
              child: CroppedPicture(
                ImgCrop(0, 0, 0.5, 0.5),
                SizedBox(key: whole, width: 800, height: 600),
              ),
            ),
          ),
        ),
      );
      final shown = t.getRect(find.byType(ClipRect).last);
      expect(shown.height, closeTo(150, 0.01));
      expect(shown.width, closeTo(200, 0.01), reason: 'keeps 400:300');
    });

    testWidgets('a cropped picture carries a crop mark', (t) async {
      final cropped = Img.fromJson({
        ..._img.toJson(),
        'crop': [0.5, 0.5, 1, 1],
      });
      await pumpScreen(
        t,
        Scaffold(body: Column(children: [CommonsFigure(cropped)])),
      );
      expect(find.byKey(CommonsFigure.croppedKey), findsOneWidget);
      expect(
        find.bySemanticsLabel('cropped from the original'),
        findsOneWidget,
      );
    });

    testWidgets('a whole picture has no crop mark', (t) async {
      await pumpScreen(
        t,
        const Scaffold(body: Column(children: [CommonsFigure(_img)])),
      );
      expect(find.byKey(CommonsFigure.croppedKey), findsNothing);
    });
  });

  testWidgets('no backing when the picture cannot be loaded', (t) async {
    await pumpScreen(
      t,
      const Scaffold(
        body: Column(
          children: [
            CommonsFigure(
              Img(
                url: '',
                title: 'Piston',
                author: 'A. Author',
                licence: 'CC BY-SA 4.0',
                pageUrl: 'https://commons.wikimedia.org/wiki/File:X.png',
              ),
            ),
          ],
        ),
      ),
    );
    expect(find.byKey(CommonsFigure.backingKey), findsNothing);
  });
}
