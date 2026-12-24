import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/ui/review_screen.dart';
import 'package:tutor/widgets/cue_chip.dart';

import '../support/drill.dart';
import '../support/fake_rtdb.dart';
import '../support/fake_stream.dart';
import '../support/label_finders.dart';
import '../support/learn_finders.dart';
import '../support/ui.dart';

const _sync = 'Sync Anki & credit';

// Opens the drill (first question answered) over an [AnkiSync] on [launcher];
// [now] is its clock.
Future<(FakeRtdb, FakeStream, AnkiSync)> _open(
  WidgetTester t,
  AnkiLauncher launcher, {
  DateTime Function()? now,
}) async {
  final db = fixtureDb();
  final stream = FakeStream();
  final s = await fixtureServices(db, stream);
  final anki = AnkiSync(relay: s.relay, launcher: launcher, now: now);
  await pumpScreen(
    t,
    ReviewScreen(services: s, drill: true, anki: anki),
    size: const Size(412, 915),
    settle: false,
  );
  await answer(t, db, stream, data: drillQuestion());
  return (db, stream, anki);
}

// A clock that jumps 61 s per read: the deadline has passed at the first check.
DateTime Function() _jump() {
  final t0 = DateTime(2026, 10, 15, 12);
  var calls = 0;
  return () => t0.add(Duration(seconds: 61 * calls++));
}

Future<void> _tick(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
  await sent(t);
}

void main() {
  testWidgets('polls anki_status each second until the credit rises', (
    t,
  ) async {
    final launcher = FakeLauncher();
    final (db, stream, _) = await _open(t, launcher);
    await t.tap(spoken(_sync));
    await sent(t);
    // The baseline comes first, so a fast sync cannot be missed.
    expect(lastRequest(db).$2['kind'], 'anki_status');
    await answer(t, db, stream, data: ankiStatus(5), settle: false);
    await sent(t);
    expect(launcher.launches, 1);
    // The bar: AnkiDroid was told, now its reviews are counted.
    expect(cueOfKind(CueKind.pending), findsNothing);
    expect(bySpoken('Counting the Anki reviews'), findsOne);
    expect(find.text('2/2'), findsOne);
    // Not yet: the same 5, so it polls again a second later.
    await _tick(t);
    await answer(t, db, stream, data: ankiStatus(5), settle: false);
    await _tick(t);
    await answer(
      t,
      db,
      stream,
      data: {
        ...ankiStatus(8),
        'unavailable': {'until': 1792000000, 'reason': 'limit'},
      },
    );
    expect(cueLabelled('+3 min from Anki'), findsOne);
    expect(cueOfKind(CueKind.ok), findsOne);
    expect(find.text('3'), findsOne);
    // The PC's Claude-out marker reaches the banner.
    expect(spokenHas('Claude limit'), findsOne);
    expect(spoken(_sync), findsOne);
  });

  testWidgets('gives up after the timeout, tolerating a bad poll', (t) async {
    final clock = DateTime(2026, 10, 15, 12);
    var calls = 0;
    final (db, stream, _) = await _open(
      t,
      FakeLauncher(),
      // The deadline is +60 s; the checks read +30 s, then +60 s: one poll.
      now: () => clock.add(Duration(seconds: 30 * calls++)),
    );
    await t.tap(spoken(_sync));
    await sent(t);
    await answer(t, db, stream, data: ankiStatus(5), settle: false);
    await _tick(t);
    await answer(t, db, stream, data: {'credited_today_min': 'x'});
    expect(cueLabelled('No new credit from Anki yet', prefix: true), findsOne);
  });

  testWidgets('a failed baseline still syncs; the wait ends at the timeout', (
    t,
  ) async {
    final launcher = FakeLauncher();
    final (db, stream, _) = await _open(t, launcher, now: _jump());
    await t.tap(spoken(_sync));
    await sent(t);
    await answer(t, db, stream, code: 'worker_error');
    expect(launcher.launches, 1);
    expect(cueLabelled('No new credit from Anki yet', prefix: true), findsOne);
  });

  testWidgets('a PC that never answers cannot hold the run', (t) async {
    final launcher = FakeLauncher();
    final (_, _, _) = await _open(t, launcher, now: _jump());
    await t.tap(spoken(_sync));
    await sent(t);
    // The intent did not wait for the baseline.
    expect(launcher.launches, 1);
    // The bar: AnkiDroid was told, now its reviews are counted.
    expect(cueOfKind(CueKind.pending), findsNothing);
    expect(bySpoken('Counting the Anki reviews'), findsOne);
    expect(find.text('2/2'), findsOne);
    await t.pump(const Duration(seconds: 11));
    expect(cueLabelled('No new credit from Anki yet', prefix: true), findsOne);
    expect(spoken(_sync), findsOne);
  });

  testWidgets('leaving during the wait stops the polls', (t) async {
    final (db, stream, anki) = await _open(t, FakeLauncher());
    await t.tap(spoken(_sync));
    await sent(t);
    await answer(t, db, stream, data: ankiStatus(5), settle: false);
    await sent(t);
    final before = lastRequest(db).$1;
    await t.pumpWidget(const SizedBox());
    anki.dispose();
    await t.pump(const Duration(seconds: 3));
    expect(lastRequest(db).$1, before);
  });

  testWidgets('without AnkiDroid it says so', (t) async {
    final missing = FakeLauncher(ok: false);
    final (_, _, _) = await _open(t, missing);
    await t.tap(spoken(_sync));
    await sent(t);
    expect(
      cueLabelled('AnkiDroid did not start a sync', prefix: true),
      findsOne,
    );
    expect(cueOfKind(CueKind.error), findsOne);
    expect(missing.launches, 1);
    // The unanswered baseline gives up on its own.
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('the button is hidden where the intent cannot run', (t) async {
    await _open(t, FakeLauncher(supported: false));
    expect(spoken(_sync), findsNothing);
  });

  group('ChannelAnkiLauncher', () {
    const channel = MethodChannel('com.kuhy.tutor/anki');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('sync: true, null and a platform error', () async {
      final launcher = ChannelAnkiLauncher();
      final answers = <Object? Function()>[
        () => true,
        () => null,
        () => throw PlatformException(code: 'x'),
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'sync');
        return answers.removeAt(0)();
      });
      expect(await launcher.sync(), isTrue);
      expect(await launcher.sync(), isFalse);
      expect(await launcher.sync(), isFalse);
      // No native side at all (web, desktop).
      messenger.setMockMethodCallHandler(channel, null);
      expect(await launcher.sync(), isFalse);
    });

    test('supported: Android only, never the web build', () {
      expect(ChannelAnkiLauncher(platform: _no).supported, isFalse);
      expect(ChannelAnkiLauncher(platform: _yes).supported, isTrue);
      // flutter_test runs as Android, off the web.
      expect(defaultTargetPlatform, TargetPlatform.android);
      expect(ChannelAnkiLauncher().supported, isTrue);
      debugAnkiSupported = false;
      addTearDown(() => debugAnkiSupported = null);
      expect(ChannelAnkiLauncher().supported, isFalse);
    });
  });
}

bool _no() => false;
bool _yes() => true;
