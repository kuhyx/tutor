// A module that waits for another subject says so: the hourglass and the
// refs on the list tile, the hourglass alone on a phone grid tile.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/plan.dart';
import 'package:tutor/plan/plan_ops.dart';
import 'package:tutor/ui/learn_bits.dart';
import 'package:tutor/ui/module_tile.dart';
import 'package:tutor/ui/plan_grid.dart';

import '../support/ui.dart';

Module _module({List<String>? waiting}) => Module.fromJson({
  'id': 'primes',
  'title': 'Prime numbers',
  'status': 'locked',
  'needs': ['lean-4', 'calc/limits'],
  'waiting': ?waiting,
});

void main() {
  test('needs is sent back on an edit, waiting never; both survive one', () {
    final m = _module(waiting: ['lean-4']);
    expect(m.needs, ['lean-4', 'calc/limits']);
    expect(m.waiting, ['lean-4']);
    expect(m.toJson()['needs'], ['lean-4', 'calc/limits']);
    expect(m.toJson().containsKey('waiting'), isFalse);
    final renamed = renameModule([m], 0, 'Primes').single;
    expect(renamed.needs, m.needs);
    expect(renamed.waiting, m.waiting);
    expect(waitingRef('calc/limits'), 'calc → limits');
    expect(waitingLabel(['lean-4']), 'Waits for lean 4');
  });

  for (final (waiting, lines) in [
    (['lean-4', 'calc/limits'], 1),
    (<String>[], 0),
    (null, 0),
  ]) {
    testWidgets('the waiting line: $waiting', (t) async {
      await pumpScreen(
        t,
        Scaffold(
          body: ModuleProgressTile(
            module: _module(waiting: waiting),
            onRetry: () {},
          ),
        ),
      );
      expect(find.byType(WaitingFor), findsNWidgets(lines));
      expect(find.text('lean 4, calc → limits'), findsNWidgets(lines));
      // The tile's merged label carries it too.
      expect(
        find.bySemanticsLabel(RegExp('Waits for lean 4, calc → limits')),
        findsNWidgets(lines),
      );
      await pumpScreen(
        t,
        Scaffold(
          body: PlanFit(
            header: const [],
            plan: Plan(
              rev: 1,
              status: 'approved',
              modules: [_module(waiting: waiting)],
            ),
            progress: null,
            onRetry: () {},
            onReview: (_) {},
          ),
        ),
        size: const Size(400, 800),
      );
      expect(find.byIcon(Icons.hourglass_empty), findsNWidgets(lines));
      expect(find.text('lean 4, calc → limits'), findsNothing);
    });
  }
}
