import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/widgets/count_badge.dart';
import 'package:tutor/widgets/text_free_theme.dart';

import '../support/no_words.dart';

Future<void> _pump(WidgetTester t, Widget child) => t.pumpWidget(
  MaterialApp(
    theme: textFreeTheme(buildLightTheme()),
    darkTheme: textFreeTheme(buildDarkTheme()),
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('a badge, a badge on a glyph, a stat and an id chip', (t) async {
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CountBadge(7, icon: Icons.today),
          Builder(builder: (c) => CountBadge(2, color: c.statusColors.danger)),
          CountBadge.on(const Icon(Icons.mail), count: 4),
          CountBadge.on(const Icon(Icons.mail), count: 0),
          Builder(
            builder: (c) => GlyphStat(
              Icons.timer,
              '18',
              color: Theme.of(c).colorScheme.primary,
              size: 20,
            ),
          ),
          const IdChip('20261012-170448-5b71'),
          const IdChip('ab'),
        ],
      ),
    );
    expect(find.text('7'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    // The chip shows the short tail of the id, in the shared pill.
    expect(find.widgetWithText(AppPill, '5b71'), findsOneWidget);
    expect(find.text('ab'), findsOneWidget);
    await expectNoWords(t, 'badges');
  });
}
