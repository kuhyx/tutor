import 'package:flutter_test/flutter_test.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

final Finder _openButton = find.byIcon(Icons.open_in_new);
final Finder _backButton = find.byIcon(Icons.undo);
final Finder _endButton = find.byIcon(Icons.close);
final Finder _mark = find.byIcon(Icons.warning_amber);

void main() {
  testWidgets('it holds the screen until the credit is there', (tester) async {
    final bench = GateBench();
    await bench.start(tester);
    expect(find.text('0/12'), findsOneWidget);
    expect(bench.screen.held, true);
    bench.ledger.writeAsStringSync('7');
    await bench.until(tester, () => find.text('7/12').evaluate().isNotEmpty);
    expect(bench.codes, isEmpty);
    await bench.end(tester);
    expect(bench.codes, [EveningExit.ok]);
    expect(bench.screen.held, false);
  });

  testWidgets('a ledger that cannot be read keeps it, with a mark', (
    tester,
  ) async {
    final bench = GateBench()..ledger.writeAsStringSync('?');
    await bench.start(tester);
    expect(_mark, findsOneWidget);
    expect(find.textContaining('/12'), findsNothing);
    bench.ledger.writeAsStringSync('3');
    await bench.until(tester, () => _mark.evaluate().isEmpty);
    expect(find.text('3/12'), findsOneWidget);
    await bench.end(tester);
  });

  testWidgets('the evening can be ended, with its own code', (tester) async {
    final bench = GateBench();
    await bench.start(tester);
    await tester.tap(_endButton);
    await bench.until(tester, () => bench.codes.isNotEmpty);
    expect(bench.codes, [EveningExit.endEvening]);
  });

  testWidgets('the day has no way out, in the lock and in the strip', (
    tester,
  ) async {
    final bench = GateBench(isDay: true);
    await bench.start(tester);
    expect(_endButton, findsNothing);
    await tester.tap(_openButton);
    await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
    expect(_endButton, findsNothing);
    await bench.end(tester);
    expect(bench.codes, [EveningExit.ok]);
  });

  testWidgets('the tutor is held on the screen, then the lock is back', (
    tester,
  ) async {
    final bench = GateBench();
    await bench.start(tester);
    await tester.tap(_openButton);
    await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
    await bench.until(tester, () => bench.done.isNotEmpty);
    expect(bench.done, ['hold --tutor / none']);
    expect(bench.screen.held, false);
    bench.ledger.writeAsStringSync('5');
    await GateBench.settle(tester);
    await tester.tap(_backButton);
    // The lock has the keys a moment before its page is drawn.
    await bench.until(
      tester,
      () => bench.screen.held && _openButton.evaluate().isNotEmpty,
    );
    expect(find.text('5/12'), findsOneWidget);
    expect(_mark, findsNothing);
    // And again: the hold has not failed.
    await tester.tap(_openButton);
    await bench.until(
      tester,
      () => bench.done.where((line) => line.startsWith('hold')).length == 2,
    );
    await bench.end(tester);
  });

  testWidgets('the evening can be ended from the strip', (tester) async {
    final bench = GateBench();
    await bench.start(tester);
    await tester.tap(_openButton);
    await bench.until(tester, () => _endButton.evaluate().isNotEmpty);
    await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
    await tester.tap(_endButton);
    await bench.until(tester, () => bench.codes.isNotEmpty);
    expect(bench.codes, [EveningExit.endEvening]);
  });

  testWidgets('without the hold, or in a demo, it is the browser', (
    tester,
  ) async {
    for (final (hasHold, isProduction) in [(false, true), (true, false)]) {
      final bench = GateBench(hasHold: hasHold, isProduction: isProduction);
      await bench.start(tester);
      await tester.tap(_openButton);
      await bench.until(tester, () => bench.done.isNotEmpty);
      expect(bench.done, ['browser http://127.0.0.1:8778/app/']);
      await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
      await bench.end(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('without a browser the lock stays, with a mark', (tester) async {
    final bench = GateBench(hasBrowser: false);
    await bench.start(tester);
    await tester.tap(_openButton);
    await bench.until(tester, () => _mark.evaluate().isNotEmpty);
    expect(bench.screen.held, true);
    expect(bench.screen.asked, isNot(contains('ungrab')));
    expect(bench.done, isEmpty);
    await bench.end(tester);
  });

  testWidgets('a hold that dies gives i3 back and opens the browser', (
    tester,
  ) async {
    final bench = GateBench();
    await bench.start(tester);
    await tester.tap(_openButton);
    await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
    await bench.until(tester, () => bench.done.isNotEmpty);
    await GateBench.settle(tester);
    bench.killHold();
    await bench.until(tester, () => bench.done.length == 3);
    expect(bench.done.skip(1), [
      'i3 mode "default"',
      'browser http://127.0.0.1:8778/app/',
    ]);
    expect(_backButton, findsOneWidget);
    // It is not tried again.
    await tester.tap(_backButton);
    // The lock has the keys a moment before its page is drawn.
    await bench.until(
      tester,
      () => bench.screen.held && _openButton.evaluate().isNotEmpty,
    );
    await tester.tap(_openButton);
    await bench.until(tester, () => bench.done.length == 4);
    expect(bench.done.last, startsWith('browser'));
    await bench.end(tester);
  });

  testWidgets('a hold that ends at once is no open screen', (tester) async {
    final bench = GateBench()..mark('broken');
    await bench.start(tester);
    await tester.tap(_openButton);
    await bench.until(
      tester,
      () => bench.done.any((line) => line.startsWith('browser')),
    );
    await bench.until(tester, () => _backButton.evaluate().isNotEmpty);
    await bench.end(tester);
  });
}
