/// The Firebase identifiers the sync layer talks to.
///
/// This app's own values are in `firebase_compiled.dart`; an app that embeds
/// the tutor (`package:tutor/tutor.dart`) brings its own. So nothing but
/// `main.dart` may import that file: a host has no `firebase_local.dart`.
library;

import 'package:rtdb_relay/rtdb_relay.dart' show RelayFirebaseConfig;

/// The four identifiers the sync layer needs.
class FirebaseConfig extends RelayFirebaseConfig {
  /// Creates a config; tests pass fakes.
  const new({
    required super.apiKey,
    required super.databaseUrl,
    required super.syncUid,
    required super.serverClientId,
  });

  /// The same identifiers, as an embedding app holds them.
  new of(RelayFirebaseConfig host)
    : this(
        apiKey: host.apiKey,
        databaseUrl: host.databaseUrl,
        syncUid: host.syncUid,
        serverClientId: host.serverClientId,
      );

  /// Names of the identifiers that are empty in this build.
  List<String> get missing => [
    if (apiKey.isEmpty) 'apiKey',
    if (databaseUrl.isEmpty) 'databaseUrl',
    if (syncUid.isEmpty) 'syncUid',
  ];

  /// Whether the app can sign in and reach the database at all.
  bool get isComplete => missing.isEmpty;
}
