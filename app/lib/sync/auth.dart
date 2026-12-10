/// The signed-in session: Google ID token -> Firebase refresh token in the
/// keystore -> short-lived ID tokens for every RTDB request (the shared
/// `rtdb_relay` package, with the tutor's own Google sign-in backend).
library;

import 'package:crdt_sync/crdt_sync.dart'
    show FirebaseCredentialStore, FirebaseCredentials;
import 'package:crdt_sync_flutter/crdt_sync_flutter.dart'
    show keystoreCredentialStore;
import 'package:rtdb_relay/rtdb_relay.dart' as relay;
import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/sync/google_sign_in_backend.dart';

export 'package:rtdb_relay/rtdb_relay.dart' show SignInOutcome;

/// Owns the Firebase session for this install.
class TutorAuth extends relay.RelayAuth {
  /// Creates the auth wrapper. Tests pass a memory `store` and fake `http`.
  new({
    required FirebaseConfig super.config,
    required super.store,
    super.httpClient,
    super.clock,
    super.adopt,
  }) : super(googleToken: googleIdToken);
}

/// The keystore-backed credential store (Android keystore; web storage).
///
/// Stored under crdt_sync_flutter's shared `firebase.credentials` key, whose
/// every write is copied to the login mirror, so a reinstall comes back signed
/// in. A session saved by an earlier build under `tutor.firebase.credentials`
/// is adopted on first load (and so mirrored too).
// coverage:ignore-start
FirebaseCredentialStore secureCredentialStore() => _MirroredCredentialStore(
  keystoreCredentialStore(),
  relay.secureCredentialStore(_kLegacyKey),
);

const _kLegacyKey = 'tutor.firebase.credentials';

class _MirroredCredentialStore implements FirebaseCredentialStore {
  new(this._current, this._legacy);

  final FirebaseCredentialStore _current;
  final FirebaseCredentialStore _legacy;

  @override
  Future<FirebaseCredentials?> load() async {
    final current = await _current.load();
    if (current != null) return current;
    final old = await _legacy.load();
    if (old != null) await _current.save(old);
    return old;
  }

  @override
  Future<void> save(FirebaseCredentials credentials) =>
      _current.save(credentials);

  @override
  Future<void> clear() async {
    await _current.clear();
    await _legacy.clear();
  }
}
// coverage:ignore-end
