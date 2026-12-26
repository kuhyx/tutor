/// The Firebase identifiers compiled into the tutor's own build.
///
/// The literal values live in the gitignored `firebase_local.dart`, written
/// by `tool/write_firebase_config.dart` (see app/README.md). This repo is
/// public, so the uid / API key never appear in source (DOCS-contract §10).
library;

import 'package:tutor/config/firebase_config.dart';
import 'package:tutor/config/firebase_local.dart' as local;

/// What `main.dart` starts the app with.
const compiledConfig = FirebaseConfig(
  apiKey: local.kFirebaseApiKey,
  databaseUrl: local.kFirebaseDatabaseUrl,
  syncUid: local.kFirebaseSyncUid,
  serverClientId: local.kGoogleServerClientId,
);
