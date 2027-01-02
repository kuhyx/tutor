import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor_gate/src/gate_screen.dart';

import 'support.dart';

void main() {
  for (final size in [(1366, 768), (2560, 1440)]) {
    testWidgets('the lock on $size holds WCAG AAA', (tester) async {
      final bench = GateBench()..size = size;
      await bench.start(tester);
      expect(find.byType(GateScreen), findsOneWidget);
      await expectWcagAaa(tester);
      bench.ledger.writeAsStringSync('no number');
      await bench.until(
        tester,
        () => find.byIcon(Icons.warning_amber).evaluate().isNotEmpty,
      );
      await expectWcagAaa(tester);
      await bench.end(tester);
    });

    testWidgets('the strip on $size holds WCAG AAA', (tester) async {
      final bench = GateBench()..size = size;
      await bench.start(tester);
      await tester.tap(find.byIcon(Icons.open_in_new));
      await bench.until(
        tester,
        () => find.byType(CornerStrip).evaluate().isNotEmpty,
      );
      // The window is as big as the strip now.
      final area = bench.screen.corners.last;
      tester.view.physicalSize = Size(
        area.width.toDouble(),
        area.height.toDouble(),
      );
      await tester.pump();
      expect(tester.takeException(), null);
      await expectWcagAaa(tester, reflow: false);
      await bench.end(tester);
    });
  }
}
