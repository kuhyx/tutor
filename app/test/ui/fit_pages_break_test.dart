// A block taller than a page starts on the page it follows, so a short
// block before it never sits alone on an otherwise empty first page
// (kuhy, 2026-12-10): chat turns, lessons, every FitPages screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/fit_pages.dart';

import '../support/fit.dart';

Future<FitPageController> _pump(WidgetTester t, List<double> heights) async {
  final c = FitPageController();
  await pumpFit(
    t,
    Scaffold(
      body: SizedBox(
        height: 400,
        child: FitPages(
          controller: c,
          children: [
            for (final (i, h) in heights.indexed)
              SizedBox(key: ValueKey(i), height: h, child: Text('b$i')),
          ],
        ),
      ),
    ),
  );
  return c;
}

void main() {
  testWidgets('a tall block starts on the first page after a short one', (
    t,
  ) async {
    final c = await _pump(t, [40, 900]);
    expect(c.page, 0);
    final origin = t.getTopLeft(find.byKey(const ValueKey(0))).dy;
    c.next();
    await t.pumpAndSettle();
    // Page 2 continues the tall block: its top was already on page 1
    // (the old break gave the short block a page of its own).
    expect(t.getTopLeft(find.byKey(const ValueKey(1))).dy, lessThan(origin));
  });

  testWidgets('a block that fits a page still moves to the next one', (
    t,
  ) async {
    final c = await _pump(t, [300, 200]);
    expect(c.count, 2);
    expect(c.page, 0);
    final top = t.getTopLeft(find.byKey(const ValueKey(0))).dy;
    c.next();
    await t.pumpAndSettle();
    // Page 2 opens on the second block, at the first block's old top.
    expect(t.getTopLeft(find.byKey(const ValueKey(1))).dy, top);
  });

  testWidgets('a tall block after a fuller page gets a page of its own', (
    t,
  ) async {
    final c = await _pump(t, [120, 900]);
    final top = t.getTopLeft(find.byKey(const ValueKey(0))).dy;
    c.next();
    await t.pumpAndSettle();
    // Page 2 opens on the tall block's top, at the first block's old top.
    expect(t.getTopLeft(find.byKey(const ValueKey(1))).dy, top);
  });
}
