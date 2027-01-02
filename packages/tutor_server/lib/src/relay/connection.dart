/// Where the relay connects and as whom: all of it is in `~/.config`.
///
/// The address of the database is crdt-sync's `firebase.json`; the session is
/// the one of the app `tutor`, which `seed_session` makes once.
library;

import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:crdt_sync/crdt_sync_io.dart';
import 'package:rtdb_relay_dart/rtdb_relay_pc.dart';
import 'package:tutor_server/src/relay/tree.dart';

final _namespace = RegExp(r'^sandbox/[a-z0-9_-]+$');

/// The part of the database that [environment] names: empty for the live tree,
/// or `sandbox/<slot>` for the worker of a test build of the app.
///
/// Anything else is a [SetupError]: a typo must never serve the live tree.
String relayNamespace([Map<String, String>? environment]) {
  const name = 'TUTOR_SYNC_NAMESPACE';
  final said = (environment ?? Platform.environment)[name] ?? '';
  if (said.isNotEmpty && !_namespace.hasMatch(said)) {
    throw SetupError("$name='$said' must be empty or sandbox/<a-z0-9_->");
  }
  return said;
}

/// The file [name] below the `.config` of the home that [environment] names.
///
/// Only that home counts: a made-up one must never sign in as the real user.
File configFile(Map<String, String>? environment, String name) {
  final home = (environment ?? Platform.environment)['HOME'] ?? '';
  if (home.isEmpty) throw const SetupError('HOME is not set');
  return File('$home/.config/$name');
}

/// The file with the passphrase that the synced apps share.
File passphraseFileOf(Map<String, String>? environment) =>
    configFile(environment, 'crdt-sync/password');

/// The passphrase that the synced apps share; empty when [file] has none or
/// cannot be read, so that the tree stays locked.
String relayPassphrase(
  RelayLog log, {
  Map<String, String>? environment,
  File? file,
}) {
  final from = file ?? passphraseFileOf(environment);
  if (!from.existsSync()) return '';
  try {
    return from.readAsStringSync().trim();
  } on FileSystemException catch (error) {
    log('WARNING', 'cannot read ${error.path}: the tree stays locked');
    return '';
  }
}

/// The name of this worker, made once and kept in [folder].
Future<String> workerId(Directory folder) async =>
    (await loadDeviceIdentity(File('${folder.path}/device_id'))).deviceId;

Future<Endpoint> _signIn(Map<String, String>? environment) async {
  final FirebaseConfig config;
  try {
    config = await loadFirebaseConfig(
      file: configFile(environment, 'crdt-sync/firebase.json'),
    );
  } on ConfigException catch (error) {
    throw SetupError('no settings for the database (${error.message})');
  }
  return await connect(
    'tutor',
    config: config,
    store: FileCredentialStore(
      configFile(environment, 'tutor/firebase_auth.json'),
    ),
  );
}

/// The tree of the signed-in user, still locked: until [unlock] every call of
/// it throws. A [SetupError] says what is missing.
Future<Tree> connectTree({
  Map<String, String>? environment,
  Endpoint? endpoint,
}) async {
  final namespace = relayNamespace(environment);
  final at = endpoint ?? await _signIn(environment);
  return Tree(
    RtdbClient(
      layout: tutorLayout,
      databaseUrl: at.url,
      idToken: at.idToken,
      httpClient: at.newHttp(),
      namespace: namespace,
      sealRequired: true,
    ),
  );
}

/// Opens [tree] with [passphrase]: it seals all it writes from now on.
///
/// An [E2eLockedError] means that there is no passphrase or a wrong one.
Future<void> unlock(
  Tree tree,
  String passphrase, {
  Argon2Params params = Argon2Params.recommended,
}) async {
  final key = await unlockRelay(tree.client, passphrase, params: params);
  tree.client.sealer = RelaySealer(key.cipher(), layout: tutorLayout);
}

/// [connectTree] and [unlock] at once, for a command that runs once.
Future<Tree> openTree(
  RelayLog log, {
  Map<String, String>? environment,
  Endpoint? endpoint,
  File? passphraseFile,
  Argon2Params params = Argon2Params.recommended,
}) async {
  final tree = await connectTree(environment: environment, endpoint: endpoint);
  try {
    final passphrase = relayPassphrase(
      log,
      environment: environment,
      file: passphraseFile,
    );
    await unlock(tree, passphrase, params: params);
    return tree;
  } on Object catch (error) {
    await tree.close();
    if (error is! RtdbError && error is! E2eLockedError) rethrow;
    throw SetupError('the tree is locked or away (${describeError(error)})');
  }
}
