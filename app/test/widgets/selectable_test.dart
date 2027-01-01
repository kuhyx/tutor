import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/widgets/selectable.dart';

void main() {
  testWidgets('a scale of its own wins over that of the page', (tester) async {
    Future<double> height(TextScaler? scaler) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: Selectable('abc', textScaler: scaler)),
        ),
      );
      return tester.getSize(find.byType(Selectable)).height;
    }

    final plain = await height(null);
    expect(await height(const TextScaler.linear(2)), greaterThan(plain));
  });
}
