import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/metrics_cap.dart';

void main() {
  testWidgets('a keyboard taller than the window leaves height 0', (t) async {
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 300)
      ..viewInsets = const FakeViewPadding(bottom: 340);
    await t.pumpWidget(
      const Align(
        child: CappedHeight(share: 0.5, child: SizedBox(width: 9, height: 90)),
      ),
    );
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(SizedBox)).height, 0);

    t.view.viewInsets = const FakeViewPadding(bottom: 200);
    await t.pump();
    expect(t.getSize(find.byType(SizedBox)).height, 50);
  });
}
