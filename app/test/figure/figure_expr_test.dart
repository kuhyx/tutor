import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/figure/figure_expr.dart';

void main() {
  final vectors = jsonDecode(
    File('../contract/figure_expr_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('every shared value comes out as on the server', () {
    for (final row in vectors['values'] as List<dynamic>) {
      final [text as String, raw as Map<String, dynamic>, want] = row as List;
      final env = {
        for (final e in raw.entries) e.key: (e.value as num).toDouble(),
      };
      final got = parseExpr(text, env.keys.toSet())(env);
      expect(
        got,
        want == null ? isNaN : closeTo(want as num, 1e-9),
        reason: text,
      );
    }
  });

  test('every shared mistake is refused', () {
    for (final text in vectors['errors'] as List<dynamic>) {
      expect(
        () => parseExpr(text as String, {'x'}),
        throwsFormatException,
        reason: '$text',
      );
    }
  });

  test('the functions the vectors leave out', () {
    double of(String text) => parseExpr(text, {})({});
    expect(of('tan(0) + asin(0) + acos(1) + atan(0)'), 0);
    expect(of('abs(-2) + exp(0) + log2(8)'), closeTo(6, 1e-9));
    expect(of('floor(1.5) + ceil(1.5) + min(1, 2) + max(1, 2)'), 6);
    expect(of('floor(1/0)'), isNaN);
    expect(parseExpr('k', {'k'})({}), isNaN); // a name without a value
  });

  test('an expression has limits', () {
    expect(() => parseExpr('${'1+' * 200}1', {}), throwsFormatException);
    expect(
      () => parseExpr('${'(' * 50}1${')' * 50}', {}),
      throwsFormatException,
    );
  });
}
