// The tutor as a page of another app (`package:tutor/tutor.dart`).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/tutor.dart';
import 'package:tutor/ui/home_screen.dart';
import 'package:tutor/ui/plan_screen.dart';
import 'package:tutor/ui/session/session_screen.dart';
import 'package:tutor/ui/tutor_view.dart' show loadCodeFont;

import '../support/fake_stream.dart';
import '../support/ui.dart';

const _config = RelayFirebaseConfig(
  apiKey: 'k',
  databaseUrl: 'https://fake',
  syncUid: 'right',
  serverClientId: 'client',
);

/// A host app with one button that opens the tutor.
Future<TutorServices> _openInHost(
  WidgetTester t, {
  String subject = 'garden',
}) async {
  final s = await fixtureServices(fixtureDb(), FakeStream());
  await s.auth.signInWithGoogle(tokenFetcher: () async => 'g');
  t.view
    ..physicalSize = const Size(1366, 900)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      title: 'Host',
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => TutorView(
                config: _config,
                subject: subject,
                open: () async => s,
              ),
            ),
          ),
          child: const Text('host page'),
        ),
      ),
    ),
  );
  await t.tap(find.text('host page'));
  await t.pumpAndSettle();
  return s;
}

NavigatorState _tutorPages(WidgetTester t) =>
    Navigator.of(t.element(find.byType(PlanScreen)));

/// The phone's back button.
Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void _atHost() {
  expect(find.text('host page'), findsOneWidget);
  expect(find.byType(TutorView), findsNothing);
}

void main() {
  testWidgets('opens the plan of its subject; the arrow returns', (t) async {
    await _openInHost(t);
    expect(t.widget<PlanScreen>(find.byType(PlanScreen)).subject, 'garden');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    _atHost();
    // A window has no system back: the arrow is drawn there only.
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a lesson of its subject starts from the plan', (t) async {
    await _openInHost(t, subject: 'car');
    await t.tap(find.bySemanticsLabel('Continue learning'));
    await t.pumpAndSettle();
    final lesson = t.widget<SessionScreen>(find.byType(SessionScreen));
    expect(lesson.subject, 'car');
    expect(lesson.resume, isTrue);
    await _back(t);
    expect(find.byType(PlanScreen), findsOneWidget);
  });

  testWidgets('the phone back button closes one tutor page at a time', (
    t,
  ) async {
    await _openInHost(t);
    final pages = _tutorPages(t);
    pages
        .push<void>(MaterialPageRoute(builder: (_) => const Text('lesson')))
        .ignore();
    await t.pumpAndSettle();
    showDialog<void>(
      context: t.element(find.text('lesson')),
      builder: (_) => const Text('question'),
    ).ignore();
    await t.pumpAndSettle();
    await _back(t);
    expect(find.text('question'), findsNothing);
    expect(find.text('lesson'), findsOneWidget);
    await _back(t);
    expect(find.byType(PlanScreen), findsOneWidget);
    await _back(t);
    _atHost();
  });

  testWidgets('back while still on its first page returns to the host', (
    t,
  ) async {
    // Signed out: the sign-in screen is the tutor's first page.
    final s = await fixtureServices(fixtureDb(), FakeStream());
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => TutorView(
                  config: _config,
                  subject: 'garden',
                  open: () async => s,
                ),
              ),
            ),
            child: const Text('host page'),
          ),
        ),
      ),
    );
    await t.tap(find.text('host page'));
    await t.pumpAndSettle();
    expect(find.byType(HomeScreen), findsNothing);
    await _back(t);
    _atHost();
  });

  testWidgets('the window keeps the name of the host', (t) async {
    await _openInHost(t);
    expect(
      t.widgetList<Title>(find.byType(Title)).map((w) => w.title),
      everyElement('Host'),
    );
  });

  test('code gets its typeface from the package, or stays readable', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final asked = <String>[];
    await loadCodeFont(_Fonts(asked));
    expect(asked, ['packages/tutor/assets/fonts/RobotoMono-Regular.ttf']);
    // This package's own build files it without the prefix.
    await loadCodeFont();
  });
}

class _Fonts extends CachingAssetBundle {
  new(this.asked);

  final List<String> asked;

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    final file = File(key.replaceFirst('packages/tutor/', ''));
    return ByteData.sublistView(file.readAsBytesSync());
  }
}
