import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/testing.dart';
import 'package:tutor/phone/phone_line.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/storage/kv_store.dart';

void main() {
  testWidgets('silent while the PC serves; says who answers and why not', (
    t,
  ) async {
    final mode = PhoneMode(
      kv: MemoryKv(),
      claude: FakePhoneClaude(),
      login: () => throw UnimplementedError(),
      serve: (_) => throw UnimplementedError(),
    );
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PhoneLine(mode))));
    expect(find.byType(Text), findsNothing);
    mode.side.value = PhoneSide.phone;
    await t.pump();
    expect(find.text(phoneServesText), findsOneWidget);
    mode.problem.value = 'not_set_up';
    await t.pump();
    expect(find.text(phoneProblemText('not_set_up')), findsOneWidget);
    for (final code in [
      'not_logged_in',
      'not_allowed',
      'limit',
      'offline',
      'no_local_model',
      'busy_update',
      'server',
    ]) {
      expect(phoneProblemText(code), isNotEmpty);
    }
  });
}
