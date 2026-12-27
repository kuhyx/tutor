/// Wiring: one instance of each logic service per app run.
library;

import 'dart:async';

import 'package:crdt_sync/crdt_sync.dart'
    show E2eReady, FirebaseCredentialStore, syncNamespace;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/feedback/feedback_sender.dart';
import 'package:tutor/focus/android_checkin_notifier.dart';
import 'package:tutor/focus/checkin_card.dart';
import 'package:tutor/focus/checkin_notifier.dart';
import 'package:tutor/focus/event_queue.dart';
import 'package:tutor/focus/focus_send.dart';
import 'package:tutor/focus/focus_timer.dart';
import 'package:tutor/history/history.dart';
import 'package:tutor/home/catalog.dart';
import 'package:tutor/home/home_loader.dart';
import 'package:tutor/log/event_log.dart';
import 'package:tutor/phone/phone_mode.dart';
import 'package:tutor/phone/phone_relay.dart';
import 'package:tutor/phone/phone_server.dart';
import 'package:tutor/phone/phone_sessions.dart';
import 'package:tutor/phone/phone_stream.dart';
import 'package:tutor/presence/client_beacon.dart';
import 'package:tutor/presence/presence_watcher.dart';
import 'package:tutor/relay/request_relay.dart';
import 'package:tutor/review/review_items.dart';
import 'package:tutor/storage/device_id.dart';
import 'package:tutor/storage/kv_open.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/sync/auth.dart';
import 'package:tutor/sync/desktop_stream.dart';
import 'package:tutor/sync/e2e_gate.dart';
import 'package:tutor/sync/put_outbox.dart';
import 'package:tutor/sync/rev_watcher.dart';
import 'package:tutor/sync/rtdb_client.dart';
import 'package:tutor/sync/rtdb_stream.dart';
import 'package:tutor/sync/wrapper_credentials.dart';
import 'package:tutor/util/load_steps.dart';
import 'package:tutor/util/ulid.dart';

/// Everything the screens need.
class TutorServices {
  /// Creates the bundle (use [open]).
  new({
    required this.config,
    required this.dev,
    required this.kv,
    required this.auth,
    required this.client,
    required this.stream,
    required this.relay,
    required this.presence,
    required this.beacon,
    required this.rev,
    required this.events,
    required this.home,
    required this.catalog,
    required this.history,
    required this.feedback,
    required this.outbox,
    this.checkinNotifier = const NoopCheckinNotifier(),
    this.recoverPassphrase,
    this.phone,
  });

  /// Opens the platform stores and builds every service. Tests inject
  /// [store], [kv] and [httpClient]; the web build passes [wrapperBase]
  /// (its own URL) so the desktop adopts the PC's session.
  static Future<TutorServices> open(
    FirebaseConfig config, {
    FirebaseCredentialStore? store,
    KvStore? kv,
    http.Client? httpClient,
    Uri? wrapperBase,
    FocusCheckinNotifier? checkinNotifier,
  }) async {
    // One HTTP client for REST, SSE, token refresh and the wrapper.
    final web = httpClient ?? http.Client();
    final track = LoadTrack.current?..at(LoadStep.store);
    final kvStore = kv ?? await openKv();
    track?.at(LoadStep.device);
    final dev = await loadDeviceId(kvStore);
    final credentials = store ?? secureCredentialStore();
    final auth = TutorAuth(
      config: config,
      store: credentials,
      httpClient: web,
      adopt: wrapperBase == null
          ? null
          : () => adoptWrapperCredentials(
              base: wrapperBase,
              client: web,
              store: credentials,
              expectedUid: config.syncUid,
            ),
    );
    // Phone mode: the Android app only; web and desktop are as before.
    final onAndroid =
        wrapperBase == null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    final sends = onAndroid ? SendWatch(web) : null;
    final client = RtdbClient(
      databaseUrl: config.databaseUrl,
      idToken: auth.idToken,
      httpClient: sends ?? web,
      // Fail closed: nothing reaches RTDB until [e2e] holds the key.
      sealRequired: true,
      // The e2e header, kept so a cold start offline still unlocks.
      kv: kvStore,
    );
    // The desktop page listens to the PC's own copy of what it writes.
    final remote = wrapperBase != null && RequestRelay.isLoopback(wrapperBase)
        ? DesktopStream(
            client,
            RtdbStream(LocalMirrorClient(wrapperBase, client)),
          )
        : RtdbStream(client);
    final ulid = UlidGenerator();
    late final TutorServices services;
    final sessions = PhoneSessions(kvStore);
    final phone = onAndroid
        ? PhoneMode(
            kv: kvStore,
            login: () => services._phoneLogin(),
            serve: (backend) => PhoneServer(
              port: backend.port,
              token: backend.token,
              remote: client,
              web: web,
              dev: dev,
              ulid: ulid,
            ),
          )
        : null;
    final stream = phone == null
        ? remote
        : PhoneStream(remote, phone, sessions);
    final events = EventLog(client: client, kv: kvStore, dev: dev, ulid: ulid);
    final history = HistoryRepo(client, kvStore);
    final outbox = PutOutbox(client, kvStore);
    final relay = phone == null
        ? RequestRelay(
            client: client,
            stream: remote,
            dev: dev,
            ulid: ulid,
            // The desktop page sends through the PC's server (no RTDB socket).
            local: wrapperBase,
            localClient: web,
          )
        : PhoneRelay(
            client: client,
            stream: remote,
            dev: dev,
            ulid: ulid,
            mode: phone,
            sessions: sessions,
            sends: sends,
          );
    services = TutorServices(
      phone: phone,
      config: config,
      dev: dev,
      kv: kvStore,
      auth: auth,
      client: client,
      stream: stream,
      relay: relay,
      // Always the PC's own beat: "offline" stays true while the phone answers.
      presence: PresenceWatcher(remote),
      beacon: ClientBeacon(
        client: client,
        dev: dev,
        platform: kIsWeb ? 'web' : 'android',
      ),
      rev: RevWatcher(stream, yieldTo: relay.inFlight),
      events: events,
      home: HomeLoader(
        client: client,
        kv: kvStore,
        events: events,
        flushMore: history.flush,
        outbox: outbox,
      ),
      catalog: Catalog(client: client, kv: kvStore),
      history: history,
      feedback: FeedbackSender(outbox: outbox, dev: dev, ulid: ulid),
      outbox: outbox,
      checkinNotifier: checkinNotifier ?? const NoopCheckinNotifier(),
      recoverPassphrase: wrapperBase == null
          ? null
          : () => fetchWrapperPassphrase(base: wrapperBase, client: web),
    );
    // Work the phone did and the PC has not got goes out now.
    if (phone != null) {
      unawaited((relay as PhoneRelay).resume());
    }
    return services;
  }

  /// The phone's server, in the Android app.
  final PhoneMode? phone;

  // What the phone's server gets; kept nowhere.
  Future<PhoneLogin> _phoneLogin() async {
    var token = '';
    try {
      token = await auth.idToken();
    } on Object catch (error) {
      // `on Object`: offline with an old token; the server syncs later.
      debugPrint('phone: no id token (${error.runtimeType})');
    }
    if (e2e.last is! E2eReady) await e2e.unlock();
    final state = e2e.last;
    return PhoneLogin(
      databaseUrl: config.databaseUrl,
      idToken: token,
      key: state is E2eReady ? state.store.key.bytes : null,
      // `sandbox/slotN` in a test build, as for every other path.
      // ignore: avoid_redundant_argument_values
      namespace: syncNamespace,
    );
  }

  /// Build-time Firebase identifiers.
  final FirebaseConfig config;

  /// This install's device id.
  final String dev;

  /// Per-install store.
  final KvStore kv;

  /// Firebase session.
  final TutorAuth auth;

  /// REST client.
  final RtdbClient client;

  /// The e2e key of [client] (DOCS-contract §12).
  late final E2eGate e2e = E2eGate(client: client, recover: recoverPassphrase);

  /// The desktop's PC wrapper hands over a missing or wrong e2e passphrase
  /// (`/app/sync-passphrase`); null on the phone, which has no wrapper.
  final Future<String?> Function()? recoverPassphrase;

  /// SSE transport.
  final RtdbStream stream;

  /// Request relay.
  final RequestRelay relay;

  /// PC presence.
  final PresenceWatcher presence;

  /// This install's `presence/clients` record, started once signed in.
  final ClientBeacon beacon;

  /// `rev.catalog` moves (one shared listen).
  final RevWatcher rev;

  /// Offline event log.
  final EventLog events;

  /// Home data.
  final HomeLoader home;

  /// Subjects with plans and cards.
  final Catalog catalog;

  /// Past sessions.
  final HistoryRepo history;

  /// Report a problem.
  final FeedbackSender feedback;

  /// Client writes kept on this install until the database answers.
  final PutOutbox outbox;

  /// The system "Still working?" prompt (Android, browser, or none).
  final FocusCheckinNotifier checkinNotifier;

  /// The focus timer, shared by every screen.
  late final FocusTimer focus = _openFocus();

  // On the phone the run ends when the app stays away for over a minute.
  FocusTimer _openFocus() {
    final timer = FocusTimer(
      kv: kv,
      queue: FocusEventQueue(kv),
      send: relaySender(relay),
      notifier: checkinNotifier,
      platform: kIsWeb ? 'pc' : 'phone',
      pick: _pickCheckinCard,
    );
    if (checkinNotifier is AndroidCheckinNotifier) timer.watchLifecycle();
    return timer;
  }

  // The check-in card, from local state only: the last cached focus status
  // names the active project's subjects (the Focus screen caches it).
  Future<ReviewItem?> _pickCheckinCard() async => await pickCheckinCard(
    catalog: catalog,
    events: events,
    subjects: (await cachedStatus(kv))?.active?.subjects ?? const [],
    now: DateTime.now().toUtc(),
  );
}
