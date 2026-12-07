// The unlock forecast's walk against contract/forecast_vectors.json, the
// file tutor/tests/test_forecast.py checks the worker's `walk` with.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/model/json.dart';
import 'package:tutor/model/stats.dart';
import 'package:tutor/model/unlock_forecast.dart';
import 'package:tutor/progress/unlock_forecast.dart';

List<Map<String, dynamic>> _cases() {
  // `flutter test` runs from app/; the contract dir is the repo root's.
  final here = Directory.current.path;
  final root = here.endsWith('/app') ? Directory.current.parent.path : here;
  final raw = File('$root/contract/forecast_vectors.json').readAsStringSync();
  return (jsonDecode(raw) as List<dynamic>).cast<Map<String, dynamic>>();
}

String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

Json _wire(UnlockDay d) => {
  'day': _iso(d.day),
  'quota': d.quota,
  'carry': d.carry,
  'required': d.required,
  'bank': d.bank,
  'simulated': d.simulated,
  'unmet': d.unmet,
};

void main() {
  for (final c in _cases()) {
    test(c['name'] as String, () {
      final node = c['forecast'] as Json;
      final inputs = UnlockInputs.fromJson(node);
      expect(inputs.toJson(), node);
      final sim = c['sim'] as Json?;
      final days = walkUnlock(
        inputs,
        sim: sim == null
            ? null
            : (day: utcDayOf(sim['day'] as String), delta: sim['delta'] as int),
      );
      expect([for (final d in days) _wire(d)], c['days']);
    });
  }

  test('stats carry the forecast when the worker sends one', () {
    final node = _cases().first['forecast'] as Json;
    const today = {
      'day': '2026-12-07',
      'credited_minutes': 0,
      'target': 30,
      'new': 0,
    };
    final old = Stats.fromJson({'today': today});
    expect(old.forecast, isNull);
    expect(old.toJson().containsKey('forecast'), isFalse);
    final now = Stats.fromJson({'today': today, 'forecast': node});
    expect(now.forecast?.quotas, node['quotas']);
    expect(now.toJson()['forecast'], node);
  });
}
