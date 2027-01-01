import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show kE2ePassphraseKey;
import 'package:crdt_sync_flutter/testing/fake_secure_storage.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/model/ids.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_event.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/sign_in_screen.dart';

import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/services.dart';
import '../support/ui.dart' show pumpScreen;

void main() {
  late FakeRtdb db;
  late FakeStream stream;

  setUp(() {
    db = FakeRtdb()
      ..root = setAt(null, 'tutor/v1-e2e/subjects/car/meta', {
        'title': 'How a car works',
        'status': 'draft',
        'created': 1,
        'rev': 1,
        'origin': 'generated',
      });
    db.root = setAt(db.root, 'tutor/v1-e2e/stats/today', {
      'day': '2026-10-12',
      'credited_minutes': 23,
      'target': 60,
      'new': 4,
    });
    stream = FakeStream();
  });

  testWidgets('a build without identifiers says so', (tester) async {
    const empty = FirebaseConfig(
      apiKey: '',
      databaseUrl: '',
      syncUid: '',
      serverClientId: 'x',
    );
    await tester.pumpWidget(
      TutorApp(config: empty, open: () async => services(db, stream)),
    );
    expect(cueContaining('write_firebase_config'), findsOneWidget);
  });

  testWidgets('a locked key asks for the password', (tester) async {
    installFakeSecureStorage();
    final needy = RtdbClient(
      databaseUrl: 'https://fake',
      idToken: () async => 'tok',
      httpClient: services(db, stream).client.httpClient,
      namespace: '',
      sealRequired: true,
    );
    await pumpScreen(
      tester,
      E2eUnlock(
        services: services(db, stream, client: needy),
        child: const SizedBox(),
      ),
    );
    expect(find.bySemanticsLabel(RegExp('^Sync is locked')), findsOneWidget);
    await expectWcagAaa(tester);
  });

  testWidgets('open failure is shown', (tester) async {
    await tester.pumpWidget(
      TutorApp(config: testConfig, open: () async => throw StateError('boom')),
    );
    await tester.pumpAndSettle();
    expect(cueContaining('boom'), findsOneWidget);
  });

  testWidgets('sign in -> Home with presence, due count and subjects', (
    tester,
  ) async {
    final s = services(db, stream);
    await tester.pumpWidget(TutorApp(config: testConfig, open: () async => s));
    await tester.pumpAndSettle();
    // Not Android in tests: the platform gate hides the button.
    expect(cueContaining('signs in from the tutor server'), findsOneWidget);
    await s.auth.signInWithGoogle(tokenFetcher: () async => 'g');
    await tester.pumpWidget(
      TutorApp(config: testConfig, open: () async => s, key: UniqueKey()),
    );
    await _planWait(tester);
    expect(find.text('How a car works'), findsOneWidget);
    expect(bySpoken('Review (', prefix: true), findsNothing); // nothing due
    expect(bySpoken('PC: checking'), findsOneWidget);
    stream.listens[Paths.workers]!
      ..add(const RtdbConnected())
      ..add(const RtdbPut('/', null));
    await tester.pumpAndSettle();
    expect(bySpoken('PC offline'), findsOneWidget);
    stream.emit(Paths.workers, const RtdbPut('/w', {'beat': 1}));
    await tester.pumpAndSettle();
    expect(bySpoken('PC online'), findsOneWidget);

    await tester.tap(glyphsLabelled('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('How a car works'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(bySpoken('Logout').first);
    await tester.pumpAndSettle();
    expect(cueContaining('signs in from the tutor server'), findsOneWidget);
  });

  testWidgets('Home shows load errors and the offline banner', (tester) async {
    final s = services(db, stream);
    await s.auth.signInWithGoogle(tokenFetcher: () async => 'g');
    db.offline = true;
    await tester.pumpWidget(TutorApp(config: testConfig, open: () async => s));
    await tester.pumpAndSettle();
    expect(cueContaining('Could not load'), findsOneWidget);
    db.offline = false;
    await tester.tap(glyphsLabelled('Refresh'));
    await tester.pumpAndSettle();
    db.offline = true;
    await tester.tap(glyphsLabelled('Refresh'));
    await tester.pumpAndSettle();
    expect(cueContaining('Offline'), findsOneWidget);
  });

  testWidgets('sign-in button: cancel, wrong account, success', (tester) async {
    var signedIn = 0;
    Future<void> pump(TutorServices s, Future<String?> Function() fetch) =>
        tester.pumpWidget(
          MaterialApp(
            home: SignInScreen(
              services: s,
              onSignedIn: () => signedIn++,
              supported: true,
              tokenFetcher: fetch,
            ),
          ),
        );
    await pump(services(db, stream), () async => null);
    await tester.tap(controlByLabel('Sign in with Google'));
    await tester.pumpAndSettle();
    expect(cueLabelled('Sign-in cancelled.'), findsOneWidget);

    await pump(services(db, stream, uid: 'other'), () async => 'g');
    await tester.tap(controlByLabel('Sign in with Google'));
    await tester.pumpAndSettle();
    expect(cueContaining('wrong account'), findsOneWidget);

    await pump(services(db, stream), () async => 'g');
    await tester.tap(controlByLabel('Sign in with Google'));
    await tester.pumpAndSettle();
    expect(signedIn, 1);
  });

  testWidgets('locked e2e key: only the lock and a retry until it opens', (
    tester,
  ) async {
    installFakeSecureStorage();
    // The header exists with cheap Argon2 params, so unlocking is quick.
    final seed = services(db, stream);
    final needy = RtdbClient(
      databaseUrl: 'https://fake',
      idToken: () async => 'tok',
      httpClient: seed.client.httpClient,
      namespace: '',
      sealRequired: true,
    );
    final s = services(db, stream, client: needy);
    await s.auth.signInWithGoogle(tokenFetcher: () async => 'g');
    await tester.pumpWidget(TutorApp(config: testConfig, open: () async => s));
    await tester.runAsync(() => Future<void>.delayed(_settle));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock), findsOneWidget);
    expect(find.text('How a car works'), findsNothing);
    expect(s.e2e.locked, isTrue);
    expect(db.log.where((l) => l.contains('v1-e2e')), isEmpty);
    installFakeSecureStorage(initial: {kE2ePassphraseKey: 'pw'});
    db.root = setAt(db.root, 'tutor/e2e', _cheapHeader);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.runAsync(() => Future<void>.delayed(_settle));
    await _planWait(tester);
    expect(s.e2e.locked, isFalse);
    expect(find.byIcon(Icons.lock), findsNothing);
  });

  // A fresh phone has no passphrase saved: the lock's dialog (built by
  // crdt_sync_flutter from package:material_ui) must open and take it.
  // Live 2026-11-22 it threw in MaterialLocalizations.of instead.
  testWidgets('locked e2e key: the lock takes the passphrase', (tester) async {
    installFakeSecureStorage();
    final seed = services(db, stream);
    final needy = RtdbClient(
      databaseUrl: 'https://fake',
      idToken: () async => 'tok',
      httpClient: seed.client.httpClient,
      namespace: '',
      sealRequired: true,
    );
    final s = services(db, stream, client: needy);
    await s.auth.signInWithGoogle(tokenFetcher: () async => 'g');
    await tester.pumpWidget(TutorApp(config: testConfig, open: () async => s));
    await tester.runAsync(() => Future<void>.delayed(_settle));
    await tester.pumpAndSettle();
    expect(s.e2e.locked, isTrue);
    db.root = setAt(db.root, 'tutor/e2e', _cheapHeader);
    await tester.tap(find.byIcon(Icons.lock));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(EditableText), 'pw');
    await tester.tap(find.byIcon(Icons.check));
    await tester.runAsync(() => Future<void>.delayed(_settle));
    await _planWait(tester);
    expect(s.e2e.locked, isFalse);
  });
}

// The start screen asks the PC for today's plan for 6 s before Home shows;
// the step bar has no endless animation that would settle that long.
Future<void> _planWait(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

const _settle = Duration(milliseconds: 300);

// A header for passphrase "pw" with Argon2id m=8, t=1 (tutor/relay/e2e.py).
const _cheapHeader =
    '{"v":1,"kdf":"argon2id","salt":"4b1P1RihoW2TnBqgn7Q+0Q==","m":8,"t":1,"p":1,"check":"pEUMpNXh5i38wAKSfk/hbh3XjmHYF91315FMyMTSxUo="}';
