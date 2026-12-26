import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/ui/common.dart';

import '../support/ui.dart';

const _note = 'https://notes.tutor.invalid/phd-roadmap/docs-design-0a1b2c3d4e';

void main() {
  testWidgets('a source link is a button only when a browser can open it', (
    t,
  ) async {
    await pumpScreen(
      t,
      const Column(
        children: [
          LinkText('arxiv.org', 'https://arxiv.org/abs/1'),
          LinkText('phd-roadmap/docs-design', _note),
        ],
      ),
    );
    expect(find.byType(TextButton), findsOneWidget);
    expect(find.text('phd-roadmap/docs-design'), findsOneWidget);
  });

  testWidgets('no browser opens for text kept on the PC', (t) async {
    final calls = <MethodCall>[];
    for (final name in ['url_launcher', 'url_launcher_linux']) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('plugins.flutter.io/$name'),
        (call) async {
          calls.add(call);
          return true;
        },
      );
    }
    await openLink(_note);
    await openLink('http://plain.example');
    expect(calls, isEmpty);
  });
}
