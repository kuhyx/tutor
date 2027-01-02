import 'package:rtdb_relay_dart/rtdb_relay_testing.dart';
import 'package:test/test.dart';
import 'package:tutor_server/src/one_by_one.dart';
import 'package:tutor_server/src/outage_retry.dart';
import 'package:tutor_server/src/relay/build_queue.dart';

void main() {
  late List<BuildUnit> made;
  late Set<String> hidden;
  late List<String> logged;
  late int synced;
  late OneByOne building;
  late BuildQueue queue;

  setUp(() {
    made = [];
    hidden = {};
    logged = [];
    synced = 0;
    building = OneByOne();
    queue = BuildQueue(
      building: building,
      make: (unit) async {
        made.add(unit);
        if (unit.$2 == 'bad') throw StateError('model down');
      },
      isHidden: (subject) => hidden.contains(subject),
      log: (level, line) => logged.add('$level $line'),
    );
  });

  Future<void> start() async => queue.start(() async => synced++);

  test('units wait for the start and come in their order, each once', () async {
    queue
      ..add(('car', 'b'))
      ..add(('car', 'a'))
      ..add(('car', 'b'));
    await pumpEventQueue();
    expect(made, isEmpty);
    await start();
    await eventually(() => synced == 2);
    expect(made, [('car', 'b'), ('car', 'a')]);
    expect(queue.units, isEmpty);
  });

  test('a unit that failed comes back only when it is forgiven', () async {
    await start();
    queue.add(('car', 'bad'));
    await eventually(() => synced == 1);
    expect(logged.single, contains('generating car/bad failed'));
    queue.add(('car', 'bad'));
    expect(queue.units, isEmpty);
    queue
      ..forgive(('car', 'bad'))
      ..add(('car', 'bad'));
    await eventually(() => synced == 2);
    expect(made, hasLength(2));
  });

  test('a subject that was archived since gets no cards', () async {
    queue.add(('car', 'a'));
    hidden.add('car');
    await start();
    await eventually(() => synced == 1);
    expect(made, isEmpty);
    expect(logged, isEmpty);
  });

  test('a request that changes a plan goes first, and then stop', () async {
    await start();
    await building.run(() async {
      queue
        ..add(('car', 'a'))
        ..add(('car', 'b'));
      await pumpEventQueue();
      expect(made, isEmpty);
      queue.stop();
    });
    await eventually(() => synced == 1);
    expect(made, [('car', 'a')]);
    expect(queue.units, [('car', 'b')]);
  });
}
