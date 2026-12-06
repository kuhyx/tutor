// The retained gate in the review lists (kuhy, 2026-12-06): a finished
// subject's due cards lead the due queue (or are all of it, Home's retained
// button), and the gate review takes the worker's `subject/card` keys for
// another subject's cards.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/util/ulid.dart';

import '../model/samples.dart';
import '../support/fake_rtdb.dart';

const _dev = '0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10';
const _pc = '9c1d2e3f-4a5b-4c6d-8e7f-0a1b2c3d4e5f';
final _t0 = DateTime.utc(2026, 10);

Map<String, Object?> _in(String module, int order) => {
  ...card,
  'module': module,
  'order': order,
};

Map<String, Object?> _meta(String status) => {...subjectMeta, 'status': status};

void main() {
  late FakeRtdb db;
  late EventLog events;
  late Catalog catalog;

  setUp(() async {
    db = FakeRtdb();
    final kv = MemoryKv();
    events = EventLog(
      client: db.client(),
      kv: kv,
      dev: _dev,
      ulid: UlidGenerator(),
    );
    catalog = Catalog(client: db.client(), kv: kv);
    await kv.set(
      kCatalogCacheKey,
      jsonEncode({
        'rev': 1,
        'subjects': {
          'car': {
            'meta': _meta('active'),
            'cards': {'a': _in('m', 1), 'b': _in('m', 2)},
          },
          'taste': {
            'meta': _meta('completed'),
            'cards': {'x': _in('t', 1)},
          },
        },
      }),
    );
    // car's cards were taught first: they are due before taste's.
    var n = 0;
    final at = _t0.millisecondsSinceEpoch;
    db.root = setAt(null, 'tutor/v1-e2e/log', {
      _pc: {
        for (final (s, c, t) in [
          ('car', 'a', at),
          ('car', 'b', at + 1),
          ('taste', 'x', at + 2),
        ])
          '01JA000000000000000000000${n++}': {
            'k': 'taught',
            's': s,
            'c': c,
            'at': t,
          },
      },
    });
    await events.pull();
  });

  final later = _t0.add(const Duration(days: 30));

  test('the finished subjects are the completed ones', () async {
    expect(retainedSubjects((await catalog.cached()).values), {'taste'});
  });

  test('the due queue: a finished subject first, then by due', () async {
    final items = await dueItems(catalog: catalog, events: events, now: later);
    expect(items.map((i) => '${i.subject}/${i.cardId}'), [
      'taste/x',
      'car/a',
      'car/b',
    ]);
  });

  test("retained only: just the finished subjects' due cards", () async {
    final items = await dueItems(
      catalog: catalog,
      events: events,
      now: later,
      retainedOnly: true,
    );
    expect(items.map((i) => '${i.subject}/${i.cardId}'), ['taste/x']);
  });

  test("the gate review takes another subject's subject/card key", () async {
    await events.record(
      ReviewEvent(
        subject: 'car',
        card: 'a',
        grade: Grade.good,
        at: later.millisecondsSinceEpoch - 1000,
        rev: 1,
      ),
    );
    final items = await gateItems(
      catalog: catalog,
      events: events,
      subject: 'car',
      cards: const ['taste/x', 'b', 'a', 'taste/gone'],
      now: later,
    );
    // Worker order kept; car/a passed since; an unknown key dropped.
    expect(items.map((i) => '${i.subject}/${i.cardId}'), ['taste/x', 'car/b']);
  });
}
