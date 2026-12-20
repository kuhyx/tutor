// Screenshot build: the real app over an in-memory database (never the
// real RTDB). `?screen=/plan/garden` opens that route over Home. Car's
// drivetrain module goes generating -> ready (rev.catalog bump) 20 s after
// the app opens (`&bump=<s>` to change it): `?screen=/plan/car` shows the
// Plan screen updating by itself. `?screen=/drill` is the pick-an-answer
// drill (a stand-in PC answers it); `?screen=/session/continue&claude=out`
// is the auto-switch: the session's request fails with claude_unavailable.
// `?screen=/session&compose=1` adds a 3-question tutor message with
// choices; `&phone=1` plays the Android app, `&keyboard=1` an open keyboard,
// `&step=3` has the first two answers already typed (resumes on 3/3);
// `&display=1366x768` sets the display the UI scale is computed for.
// `&trace=1` gives the last tutor turn a Thinking trace, `&busy=1` puts a
// researching turn in flight, `&open=1` opens the Thinking panels.
// `&lc=normal|unknown|full` makes the live session a LeetCode theory lesson.
//
// Build: tool/build_fixture.sh
import 'dart:convert';

import 'package:crdt_sync/crdt_sync.dart'
    show FirebaseCredentials, InMemoryCredentialStore;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/drill/anki_sync.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/history/history.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/model/log_event.dart';
import 'package:tutor/presence/client_beacon.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/session/answers.dart' show answersDraftKey;
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/auth.dart';
import 'package:tutor/sync/json_tree.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/sync/rev_watcher.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/session/thinking_panel.dart' show debugThinkingOpen;
import 'package:tutor/ui/ui_zoom.dart';
import 'package:tutor/util/device.dart';
import 'package:tutor/util/ulid.dart';

import '../../test/support/fake_rtdb.dart';
import 'fixture_compose.dart';
import 'fixture_data.dart';
import 'fixture_leetcode.dart';
import 'fixture_live.dart';
import 'fixture_sessions.dart' show fixtureLiveSid;
import 'fixture_stream.dart';
import 'fixture_trace.dart';
import 'fixture_worker.dart';

/// The fixture's options: the page URL's query on the web; on Android (no
/// URL) the `--dart-define=FIXTURE_QUERY=screen=/session&compose=1` build
/// define, so an emulator shows the same states.
Map<String, String> get _query => kIsWeb
    ? Uri.base.queryParameters
    : Uri.splitQueryString(const String.fromEnvironment('FIXTURE_QUERY'));

const _dev = '0b6f2c1e-8f2a-4c1d-9e3b-7a5d4c3b2a10';
const _config = FirebaseConfig(
  apiKey: 'fixture',
  databaseUrl: 'https://fake',
  syncUid: 'fixture',
  serverClientId: '',
);

Future<TutorServices> _open() async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final db = FakeRtdb()
    ..root = fixtureGenerating(setAt(null, 'tutor/v1-e2e', fixtureTree(now)));
  // The older session's transcript: the live one's first turns, stopped.
  const live = 'tutor/v1-e2e/sessions/20261012-170448-5b71';
  const old = 'tutor/v1-e2e/sessions/20261011-090000-a1b2';
  db.root = setAt(db.root, '$old/msgs', getAt(db.root, '$live/msgs'));
  db.root = setAt(db.root, '$old/meta', {
    ...getAt(db.root, '$live/meta')! as Map<String, dynamic>,
    'stopped': true,
  });
  final kv = MemoryKv();
  final q = _query;
  if (q['trace'] == '1') db.root = fixtureWithTrace(db.root);
  if (q['busy'] == '1') db.root = fixtureInFlight(db.root, now);
  final lc = q['lc'];
  if (lc != null) db.root = fixtureWithLeetcode(db.root, fixtureLeetcode(lc));
  if (q['compose'] == '1') {
    db.root = setAt(
      db.root,
      '$live/msgs/$fixtureComposeKey',
      fixtureComposeMsg(now),
    );
    // `&step=N`: the first N-1 answers typed, so the composer opens on N.
    final typed = (int.tryParse(q['step'] ?? '') ?? 1) - 1;
    if (typed > 0) {
      await kv.set(
        answersDraftKey(fixtureLiveSid, fixtureComposeKey),
        jsonEncode([for (var i = 0; i < typed; i++) 'My answer ${i + 1}']),
      );
    }
  }
  final store = InMemoryCredentialStore();
  // `&signedout=1`: no stored session, so the app shows Sign in.
  if (q['signedout'] != '1') {
    await store.save(
      FirebaseCredentials(
        idToken: 'fixture',
        refreshToken: 'fixture',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
  }
  final client = db.client();
  final stream = FixtureStream(
    client,
    () => db.root,
    change: (
      after: fixtureBumpDelay(_query),
      apply: () => db.root = fixtureCardsReady(db.root),
    ),
    // `?claude=out`: Claude kinds fail with claude_unavailable.
    worker: fixtureWorker(
      claudeOut: _query['claude'] == 'out',
      now: now ~/ 1000,
    ),
  );
  final ulid = UlidGenerator();
  final events = EventLog(client: client, kv: kv, dev: _dev, ulid: ulid);
  final outbox = PutOutbox(client, kv);
  for (final c in fixtureTaught) {
    await events.record(
      TaughtEvent(subject: 'car', card: c, at: now - 30 * 86400000),
    );
  }
  // One of them recalled a day later: mastered in the cards view.
  await events.record(
    ReviewEvent(
      subject: 'car',
      card: fixtureTaught.first,
      at: now - 29 * 86400000,
      grade: Grade.good,
      rev: 1,
    ),
  );
  return TutorServices(
    config: _config,
    dev: _dev,
    kv: kv,
    auth: TutorAuth(config: _config, store: store),
    client: client,
    stream: stream,
    relay: RequestRelay(client: client, stream: stream, dev: _dev, ulid: ulid),
    presence: PresenceWatcher(stream),
    beacon: ClientBeacon(client: client, dev: _dev, platform: 'web'),
    rev: RevWatcher(stream),
    events: events,
    home: HomeLoader(client: client, kv: kv, events: events, outbox: outbox),
    catalog: Catalog(client: client, kv: kv),
    history: HistoryRepo(client, kv),
    feedback: FeedbackSender(outbox: outbox, dev: _dev, ulid: ulid),
    outbox: outbox,
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // `&anki=1` shows the Android-only "Sync Anki & credit" row in the drill.
  if (_query['anki'] == '1') debugAnkiSupported = true;
  // `&phone=1` plays the Android app; `&keyboard=1` an open keyboard.
  // `&display=1366x768`: the screen whose UI scale applies (default: the
  // Xvfb's 4K, scale 2); `&phone=1` implies a phone's 412x915.
  final display = RegExp(r'^(\d+)x(\d+)$').firstMatch(_query['display'] ?? '');
  if (display != null) {
    debugDisplay = Size(
      double.parse(display.group(1)!),
      double.parse(display.group(2)!),
    );
  }
  if (_query['phone'] == '1') {
    debugPhone = true;
    debugDisplay ??= const Size(412, 915);
  }
  if (_query['keyboard'] == '1') debugKeyboardInset = 300;
  if (_query['open'] == '1') debugThinkingOpen = true;
  runApp(
    TutorApp(
      config: _config,
      open: _open,
      initialRoute: _query['screen'],
      // `&zoom=1.5` for screenshots of the Display size setting.
      zoom: UiZoom(initial: double.tryParse(_query['zoom'] ?? '')),
    ),
  );
}
