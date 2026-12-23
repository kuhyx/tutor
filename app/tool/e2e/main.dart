// Agent E2E build: the real app (real TutorServices, RtdbClient, SSE,
// request relay) pointed at a local Firebase RTDB emulator instead of the
// real database, with a throwaway session (an unsigned JWT: the emulator
// streams only for a parseable token; its rules are open) and an in-memory
// store. Never the compiled config; never the
// wrapper's /app/sync-credentials (the store holds a session already).
//
// `?nokey=1` (F17) starts with an empty keystore and the page's own server as
// the wrapper, so the e2e key must come from `/app/sync-passphrase` (the
// sandbox passphrase there, scripts/e2e_server.py).
//
// `?db=http://127.0.0.1:<port>` names the emulator (required; only a
// loopback URL is accepted). Plain HTTP/1.1, as the real database answers:
// the app keeps at most 4 streams, so writes still get a connection. Semantics
// are always on, so a driver finds buttons by their label in the DOM
// (scripts/e2e_drive.py).
//
// Build: fvm flutter build web --release -t tool/e2e/main.dart \
//   -o build/web_e2e --base-href /app/   (scripts/e2e_sandbox.sh build)
import 'dart:convert';

import 'package:crdt_sync/crdt_sync.dart'
    show FirebaseCredentials, InMemoryCredentialStore;
import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show clearE2ePassphrase, saveE2ePassphrase;
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/app/login_mirror_startup.dart';
import 'package:tutor/app/services.dart';
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/focus/web_checkin.dart';
import 'package:tutor/storage/kv_open.dart';
import 'package:tutor/storage/kv_store.dart';
import 'package:tutor/ui/app.dart';
import 'package:tutor/ui/deep_link.dart';
import 'package:tutor/ui/ui_zoom.dart';

const _loopback = {'127.0.0.1', 'localhost'};

/// The sandbox's e2e passphrase (scripts/e2e_key.py), never the real one:
/// the emulator's header was made with it.
const _sandboxPassphrase = 'e2e-sandbox-passphrase';

/// The emulator URL from `?db=`, or empty (the app then shows "not
/// configured") when it is missing or not on this machine.
String emulatorUrl(Uri page) {
  final db = Uri.tryParse(page.queryParameters['db'] ?? '');
  if (db == null || db.scheme != 'http' || !_loopback.contains(db.host)) {
    return '';
  }
  return db.toString();
}

/// The token scripts/e2e_server.py uses too.
String emulatorToken() {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  const claims = {
    'sub': 'e2e',
    'user_id': 'e2e',
    'iat': 0,
    'exp': 4102444800,
    'aud': 'demo-tutor',
  };
  return '${part({'alg': 'none', 'typ': 'JWT'})}.${part(claims)}.';
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // As lib/main.dart: in a browser this turns the login mirror off, whose
  // default directory throws there at the first saved passphrase.
  await restoreSyncLogin();
  SemanticsBinding.instance.ensureSemantics();
  final config = FirebaseConfig(
    apiKey: 'e2e',
    databaseUrl: emulatorUrl(Uri.base),
    syncUid: 'e2e',
    serverClientId: '',
  );
  final keyless = Uri.base.queryParameters['nokey'] == '1';
  // `keep=1`: the real IndexedDB store, so a reload is a cold start that
  // finds what the last load kept (offline-first checks); else a fresh
  // memory store per load.
  final keep = Uri.base.queryParameters['keep'] == '1';
  Future<TutorServices> open() async {
    if (keyless) {
      await clearE2ePassphrase();
    } else {
      await saveE2ePassphrase(_sandboxPassphrase);
    }
    final store = InMemoryCredentialStore();
    await store.save(
      FirebaseCredentials(
        idToken: emulatorToken(),
        refreshToken: 'e2e',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    return await TutorServices.open(
      config,
      store: store,
      kv: keep ? await openKv() : MemoryKv(),
      wrapperBase: keyless ? Uri.base : null,
      // The desktop build's browser notification (scripts/e2e_focus.py).
      checkinNotifier: createWebCheckinNotifier(),
    );
  }

  final route = routeFromUri(Uri.base);
  joinWindows(); // as lib/main.dart
  runApp(
    TutorApp(
      config: config,
      open: open,
      // The desktop deep link (`#/focus?start=1`), else `?screen=`.
      initialRoute: route ?? Uri.base.queryParameters['screen'],
      zoom: UiZoom(),
    ),
  );
}
